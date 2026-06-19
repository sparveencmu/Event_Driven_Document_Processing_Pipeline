import os
import logging
from google.cloud import storage

logger = logging.getLogger(__name__)

def download_file(bucket_name, blob_name, destination_path):
    """
    Downloads a blob from the specified Google Cloud Storage bucket to a local path.
    """
    logger.info(f"Downloading gs://{bucket_name}/{blob_name} to {destination_path}")
    try:
        storage_client = storage.Client()
        bucket = storage_client.bucket(bucket_name)
        blob = bucket.blob(blob_name)
        
        # Ensure the destination directory exists
        os.makedirs(os.path.dirname(destination_path), exist_ok=True)
        
        blob.download_to_filename(destination_path)
        logger.info(f"Successfully downloaded to {destination_path}")
        return True
    except Exception as e:
        logger.error(f"Failed to download file from GCS: {e}")
        raise
