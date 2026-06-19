# Serverless Event-Driven Document Processing Pipeline on Google Cloud

This project implements an event-driven serverless pipeline on Google Cloud Platform (GCP) that automates metadata extraction and OCR simulation for uploaded documents.

```
                  ┌──────────────────────┐
                  │   User Uploads File  │
                  └──────────┬───────────┘
                             │ (GCS Object Finalize)
                             ▼
                  ┌──────────────────────┐
                  │ Cloud Storage Bucket │
                  └──────────┬───────────┘
                             │ (Pub/Sub Event Notification)
                             ▼
                  ┌──────────────────────┐
                  │    Pub/Sub Topic     │
                  └──────────┬───────────┘
                             │ (Authenticated Push Subscription)
                             ▼
                  ┌──────────────────────┐
                  │  Cloud Run Service   │
                  │   (Flask/Gunicorn)   │
                  └──────────┬───────────┘
                             │ (Metadata Extraction / OCR Simulation)
                             ▼
                  ┌──────────────────────┐
                  │   BigQuery Dataset   │
                  │     & Metadata       │
                  └──────────────────────┘
```

---

## Project Overview & Interview Reference

This section serves as a quick reference summarizing the architecture, provisioning flow, and runtime event execution sequence.

### 1. Provisioning & Deployment Sequence (What happens during `deploy.sh`)
When the deployment script runs, it performs the following steps in sequence:
1. **Enable GCP APIs**: Activates services for Cloud Run, Pub/Sub, Storage, BigQuery, Artifact Registry, and Cloud Build.
2. **Create GCS Bucket**: Sets up the input storage bucket (`gs://[PROJECT_ID]-document-uploads`) to receive file uploads.
3. **Create Pub/Sub Topic**: Provisions the `document-uploads` messaging topic.
4. **Link Bucket Notifications to Pub/Sub**: Configures GCS to publish a notification event to the Pub/Sub topic whenever a file is successfully uploaded (`OBJECT_FINALIZE`).
5. **Set IAM Publisher Permissions**: Grants the GCS Service Agent publishing rights (`roles/pubsub.publisher`) on the target Pub/Sub topic.
6. **Create Service Accounts & IAM Roles**:
   * Creates `doc-processor-runner` to run the Cloud Run service.
   * Grants permissions to read files from GCS (`roles/storage.objectViewer`) and write rows to BigQuery (`roles/bigquery.dataEditor`, `roles/bigquery.user`).
7. **Build & Deploy Cloud Run Service**:
   * Triggers Cloud Build to compile the container using the root **Dockerfile**.
   * Uploads and registers the container image inside **Google Artifact Registry** (in the repository `cloud-run-source-deploy`).
   * Deploys the container from the registry to Cloud Run as the `document-processor` service, running with the `doc-processor-runner` service account.
   * Restricts unauthenticated access to the endpoint.
8. **Configure Pub/Sub Invoker Service Account**:
   * Creates `pubsub-run-invoker` and grants it rights (`roles/run.invoker`) to call the secure Cloud Run service.
   * Grants the Pub/Sub Service Agent token creation rights (`roles/iam.serviceAccountTokenCreator`) to enable OIDC auth.
9. **Create Pub/Sub Subscription**:
   * Creates the `document-processor-sub` push subscription targeting the Cloud Run endpoint.
   * Configures OIDC token authentication under the `pubsub-run-invoker` service account.

### 2. Runtime Execution Flow (What happens when a document is uploaded)
Once deployed, the event-driven processing follows this sequence:
1. **User Ingestion**: A user uploads a document (PDF or image) to the GCS bucket.
2. **GCS Trigger**: GCS detects the upload (`OBJECT_FINALIZE`) and publishes a notification message containing file details (bucket name, file path, upload time) to the Pub/Sub topic.
3. **Pub/Sub Push & Serverless Scaling**:
   * The Pub/Sub subscription triggers, generates an OIDC auth token, and delivers the message via a `POST` request to the Cloud Run endpoint.
   * **Scale-from-Zero (Cold Start)**: If no container instances are currently active (scale-to-zero), Cloud Run's serverless infrastructure intercepts the request, retrieves the container image from **Google Artifact Registry**, dynamically provisions a new container instance, boots up the Gunicorn/Flask app, and routes the request to it.
4. **Cloud Run Processing**:
   * The Flask API parses the JSON message, extracts the GCS file location, and downloads the file locally to `/tmp`.
   * It processes the file: extracts selectable text for PDFs (`pdfplumber`) or simulates OCR for images.
   * It calculates word counts and classifies document tags based on keywords (e.g. invoice -> `["finance", "invoice"]`).
5. **BigQuery Storage**: The app streams the metadata record (`filename`, `upload_date`, `tags`, `word_count`, `text_preview`, `file_uri`) to BigQuery (initializing the dataset and table if it's the first run).
6. **Cleanup & Respond**: The temp file is deleted and Cloud Run returns `200 OK` to Pub/Sub to acknowledge successful execution.

---

## File Structure

* `src/`
  * `app.py`: Flask entrypoint receiving Pub/Sub push messages, managing temp files, and coordinating the pipeline flow.
  * `processor.py`: The document parser (extracting PDF text using `pdfplumber`) and mock OCR engine.
  * `gcs_helper.py`: Wrapper for downloading files from Google Cloud Storage.
  * `bq_helper.py`: Wrapper to handle BigQuery initialization (checking/creating datasets & tables) and streaming row inserts.
* `requirements.txt`: Python package dependencies.
* `Dockerfile`: Container image configuration targeting Gunicorn + Flask.
* `deploy.sh`: Unified deployment and provisioning script using the `gcloud` CLI.
* `test_local.sh`: Script for testing the Flask API locally with mock Pub/Sub payloads.
* `test_cloud.sh`: Script to upload sample files to GCS and verify BigQuery results end-to-end.

---

## Prerequisites

1. Install the Google Cloud SDK ([gcloud](https://cloud.google.com/sdk/docs/install)).
2. Authenticate and set your active project:
   ```bash
   gcloud auth login
   gcloud config set project YOUR_PROJECT_ID
   ```
3. Ensure you have Python 3.8+ installed locally (if testing locally).

---

## Running Locally

To run and test the components of the pipeline on your local machine:

### 1. Install Dependencies
Make sure you have Python 3.8+ installed, then run:
```bash
pip install -r requirements.txt
```

### 2. Run the Flask Backend App
The Flask app acts as the Pub/Sub push notification receiver that downloads and processes uploaded files.
1. Authenticate with Google Cloud to allow the local app to read from GCS and write to BigQuery:
   ```bash
   gcloud auth application-default login
   ```
2. Start the Flask application:
   ```bash
   export PORT=8080
   python -m src.app
   ```
3. To simulate an event-driven file upload, open another terminal window and trigger the local test script:
   ```bash
   ./test_local.sh [YOUR_BUCKET_NAME] [YOUR_FILE_NAME]
   ```
   *(Note: The target GCS bucket must exist and contain the file for this local test to run successfully).*

### 3. Run the Streamlit Dashboard UI
The dashboard provides a visual UI of the processed metadata stored in BigQuery.
1. Ensure your local environment is authenticated (using application-default credentials as configured above).
2. Start the Streamlit application:
   ```bash
   streamlit run streamlit_app.py
   ```
3. Open the browser at the URL shown in the output (usually `http://localhost:8501`).

---

## Deploying & Running on Google Cloud

To deploy and execute the services directly on Google Cloud:

### 1. Deploy the Flask Backend Pipeline
The deployment script provisions all required Google Cloud resources (GCS Bucket, Pub/Sub Topic/Subscription, IAM roles, BigQuery tables), builds the container, and deploys it to Cloud Run:
```bash
chmod +x deploy.sh deploy_dashboard.sh test_cloud.sh
./deploy.sh
```

### 2. Deploy the Streamlit Dashboard UI
This builds the container image via Cloud Build using `Dockerfile.streamlit`, deploys it as a serverless service on Cloud Run, and links it securely to the same service account for BigQuery read-access:
```bash
./deploy_dashboard.sh
```
The public URL for the live dashboard will be output in the console upon completion.

### 3. Verify the Cloud Pipeline E2E
To test the deployed live pipeline end-to-end (uploading a mock file to GCS, triggering the Cloud Run processing, and verifying the row insertion in BigQuery), run:
```bash
./test_cloud.sh
```



---

## Future Enhancements & Next Steps

Here are several recommended improvements to transition this prototype into a production-grade system:

### 1. Integrate with Real AI/ML (Gemini)
* **Real OCR & Extraction**: Replace the mock OCR logic in `src/processor.py` by sending the image/PDF files directly to **Gemini models** (via Vertex AI) to extract actual text, tables, and structured data.
* **Document Classification & Entity Extraction**: Use Gemini to classify the document type (e.g. invoice, contract, resume) and pull out specific key entities (such as names, totals, transaction dates, and locations).
* **Language Detection & Translation**: Implement automated language detection and translate non-English documents into English (or another language) prior to storing them in BigQuery.

### 2. Enhance Storage & Costs
* **GCS Lifecycle Rules**: Configure lifecycle management rules on the Cloud Storage bucket to automatically transition older files to cheaper **Coldline** or **Archive** storage classes to optimize long-term storage costs.

### 3. Robustness & Security
* **Dead Letter Queues (DLQ)**: Update the Pub/Sub subscription to handle pipeline processing errors. If the Cloud Run service fails to process an upload 5 times consecutively, forward the message to a separate "Dead Letter" topic/bucket for manual inspection.
* **Secret Manager**: Transition any sensitive configurations or API keys out of local files or environment variables and store them in **Google Cloud Secret Manager**, mounting them securely into Cloud Run at runtime.
* **Eventarc**: Upgrade from direct Pub/Sub notifications to **Eventarc** to allow for more flexible, standard CloudEvents-compliant routing triggered by a wider array of Google Cloud services.

