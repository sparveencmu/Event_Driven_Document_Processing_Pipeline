import os
import base64
import json
import logging
import tempfile
import shutil
from datetime import datetime
from flask import Flask, request, jsonify

# Setup logging
logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")
logger = logging.getLogger(__name__)

# Import our helper modules
from src import gcs_helper
from src import processor
from src import bq_helper

app = Flask(__name__)

# Try to initialize BigQuery on application startup
try:
    bq_helper.initialize_bq()
except Exception as e:
    logger.error(f"Could not initialize BigQuery tables during startup: {e}. Will attempt dynamically during requests.")

@app.route("/", methods=["POST"])
def handle_pubsub_push():
    """
    Handles Pub/Sub push notifications.
    Decodes GCS object events, processes the file, and writes metadata to BigQuery.
    """
    envelope = request.get_json()
    if not envelope:
        logger.warning("No JSON payload received.")
        return "Bad Request: No JSON payload", 400

    pubsub_message = envelope.get("message")
    if not pubsub_message:
        logger.warning("Invalid Pub/Sub envelope: missing 'message' key.")
        return "Bad Request: Invalid Pub/Sub envelope", 400

    # Extract GCS event metadata from Pub/Sub attributes
    attributes = pubsub_message.get("attributes", {})
    event_type = attributes.get("eventType")
    
    # 1. Skip events that are not object creation (OBJECT_FINALIZE)
    if event_type and event_type != "OBJECT_FINALIZE":
        logger.info(f"Skipping event type: {event_type} (only processing OBJECT_FINALIZE).")
        return f"Skipped: Event type {event_type}", 200

    # 2. Decode the message data (GCS notification JSON payload)
    data_base64 = pubsub_message.get("data")
    if not data_base64:
        # Check if it was a verification message or attribute-only message
        logger.info("Message data is empty. Checking attributes for GCS event details.")
        bucket_name = attributes.get("bucketId")
        object_name = attributes.get("objectId")
        time_created = attributes.get("eventTime")
    else:
        try:
            data_decoded = base64.b64decode(data_base64).decode("utf-8")
            event_data = json.loads(data_decoded)
            bucket_name = event_data.get("bucket")
            object_name = event_data.get("name")
            time_created = event_data.get("timeCreated")
        except Exception as e:
            logger.error(f"Error decoding base64 data: {e}")
            return "Bad Request: Invalid base64 or JSON data", 400

    # 3. Guard: Ensure bucket and object exist (otherwise it might be a Pub/Sub test/setup event)
    if not bucket_name or not object_name:
        logger.info("No bucket or object found in payload. Treating as Pub/Sub verification message.")
        return "OK: No file to process", 200

    logger.info(f"Received notification for file: gs://{bucket_name}/{object_name}")

    # Create temporary directory for downloading the file
    temp_dir = tempfile.mkdtemp()
    filename = os.path.basename(object_name)
    temp_file_path = os.path.join(temp_dir, filename)

    try:
        # Download file from Cloud Storage
        gcs_helper.download_file(bucket_name, object_name, temp_file_path)

        # Process the file (extract text/simulate OCR)
        metadata = processor.process_file(temp_file_path, filename)

        # Add GCS specific metadata to the record
        metadata["file_uri"] = f"gs://{bucket_name}/{object_name}"
        metadata["upload_date"] = time_created or datetime.utcnow().isoformat()

        # Stream the metadata record to BigQuery (initializing if needed)
        try:
            bq_helper.stream_metadata(metadata)
        except Exception as e:
            logger.info("BigQuery insert failed. Trying to re-initialize BigQuery tables and retrying...")
            bq_helper.initialize_bq()
            bq_helper.stream_metadata(metadata)

        return jsonify({"status": "success", "file": metadata["file_uri"]}), 200

    except Exception as e:
        logger.exception(f"Error processing file gs://{bucket_name}/{object_name}: {e}")
        # Return 500 error so Pub/Sub retries the message if transient
        return f"Internal Server Error: {e}", 500

    finally:
        # Cleanup temporary files
        try:
            shutil.rmtree(temp_dir)
            logger.info(f"Cleaned up temp directory: {temp_dir}")
        except Exception as e:
            logger.warning(f"Error cleaning up temp directory {temp_dir}: {e}")

if __name__ == "__main__":
    # For local testing
    port = int(os.environ.get("PORT", 8080))
    app.run(host="0.0.0.0", port=port, debug=True)
