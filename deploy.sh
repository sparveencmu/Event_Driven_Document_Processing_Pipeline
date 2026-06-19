#!/usr/bin/env bash

# Exit on any error
set -e

# Add Google Cloud SDK to PATH
export PATH="/Users/shaziaparveen/y/google-cloud-sdk/bin:$PATH"

# Configuration variables
REGION=${REGION:-"us-central1"}
SERVICE_NAME=${SERVICE_NAME:-"document-processor"}
TOPIC_NAME=${TOPIC_NAME:-"document-uploads"}
SUBSCRIPTION_NAME=${SUBSCRIPTION_NAME:-"document-processor-sub"}
BQ_DATASET=${BQ_DATASET:-"document_metadata"}
BQ_TABLE=${BQ_TABLE:-"processed_files"}

# Get GCP Project ID
PROJECT_ID=$(gcloud config get-value project 2>/dev/null)
if [ -z "$PROJECT_ID" ]; then
  echo "Error: Could not retrieve active GCP Project ID."
  echo "Please run 'gcloud config set project [PROJECT_ID]' first."
  exit 1
fi

BUCKET_NAME=${BUCKET_NAME:-"${PROJECT_ID}-document-uploads"}
PROJECT_NUMBER=$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')

echo "================================================================="
echo " Deploying Serverless Event-Driven Document Processing Pipeline"
echo "================================================================="
echo "Project ID:        $PROJECT_ID"
echo "Project Number:    $PROJECT_NUMBER"
echo "Region:            $REGION"
echo "Cloud Run Service: $SERVICE_NAME"
echo "GCS Input Bucket:  gs://$BUCKET_NAME"
echo "Pub/Sub Topic:     $TOPIC_NAME"
echo "Pub/Sub Sub:       $SUBSCRIPTION_NAME"
echo "BigQuery Dataset:  $BQ_DATASET"
echo "BigQuery Table:    $BQ_TABLE"
echo "================================================================="

# 1. Enable Google Cloud APIs
echo "Step 1: Enabling required Google Cloud APIs..."
gcloud services enable \
  run.googleapis.com \
  pubsub.googleapis.com \
  storage.googleapis.com \
  bigquery.googleapis.com \
  artifactregistry.googleapis.com \
  cloudbuild.googleapis.com

# 2. Create the GCS Bucket
echo "Step 2: Checking and creating Cloud Storage bucket..."
if gsutil ls -b "gs://$BUCKET_NAME" &>/dev/null; then
  echo "GCS Bucket gs://$BUCKET_NAME already exists."
else
  gsutil mb -c standard -l "$REGION" "gs://$BUCKET_NAME"
  echo "Created GCS Bucket gs://$BUCKET_NAME"
fi

# 3. Create Pub/Sub Topic
echo "Step 3: Checking and creating Pub/Sub topic..."
if gcloud pubsub topics describe "$TOPIC_NAME" &>/dev/null; then
  echo "Pub/Sub topic $TOPIC_NAME already exists."
else
  gcloud pubsub topics create "$TOPIC_NAME"
  echo "Created Pub/Sub topic $TOPIC_NAME"
fi

# Grant GCS service agent permission to publish to the topic
echo "Granting Pub/Sub Publisher role to GCS service agent..."
GCS_SA="service-${PROJECT_NUMBER}@gs-project-accounts.iam.gserviceaccount.com"
gcloud pubsub topics add-iam-policy-binding "$TOPIC_NAME" \
  --member="serviceAccount:$GCS_SA" \
  --role="roles/pubsub.publisher" &>/dev/null

# 4. Configure GCS notifications
echo "Step 4: Creating Cloud Storage notification triggers..."
# List notifications to see if one is already linked to our topic
NOTIFICATIONS_LIST=$(gsutil notification list "gs://$BUCKET_NAME" 2>/dev/null || true)
if echo "$NOTIFICATIONS_LIST" | grep -q "$TOPIC_NAME"; then
  echo "GCS notifications for gs://$BUCKET_NAME are already configured to publish to $TOPIC_NAME."
else
  gsutil notification create -f json -t "$TOPIC_NAME" "gs://$BUCKET_NAME"
  echo "Linked GCS Bucket gs://$BUCKET_NAME uploads to Pub/Sub topic $TOPIC_NAME"
fi

# 5. Create Cloud Run Service Account and set permissions
echo "Step 5: Configuring Cloud Run Service Account..."
RUN_SA_NAME="doc-processor-runner"
RUN_SA_EMAIL="${RUN_SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"

if gcloud iam service-accounts describe "$RUN_SA_EMAIL" &>/dev/null; then
  echo "Service account $RUN_SA_EMAIL already exists."
else
  gcloud iam service-accounts create "$RUN_SA_NAME" \
    --display-name="Service account for Cloud Run Document Processor"
  echo "Created Service Account $RUN_SA_EMAIL"
fi

# Grant roles to Cloud Run service account
echo "Granting roles to Cloud Run service account..."
# Storage Object Viewer (to download uploaded files)
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member="serviceAccount:$RUN_SA_EMAIL" \
  --role="roles/storage.objectViewer" &>/dev/null

# BigQuery User & Data Editor (to create dataset/table and insert rows)
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member="serviceAccount:$RUN_SA_EMAIL" \
  --role="roles/bigquery.dataEditor" &>/dev/null

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member="serviceAccount:$RUN_SA_EMAIL" \
  --role="roles/bigquery.user" &>/dev/null

# 6. Deploy Cloud Run Service using Cloud Build
echo "Step 6: Deploying Cloud Run service..."
gcloud run deploy "$SERVICE_NAME" \
  --source . \
  --region "$REGION" \
  --service-account "$RUN_SA_EMAIL" \
  --no-allow-unauthenticated \
  --set-env-vars="BQ_DATASET=$BQ_DATASET,BQ_TABLE=$BQ_TABLE"

# Get Cloud Run service URL
SERVICE_URL=$(gcloud run services describe "$SERVICE_NAME" --region="$REGION" --format='value(status.url)')
echo "Cloud Run Service URL: $SERVICE_URL"

# 7. Configure Pub/Sub Push Subscription with OIDC Authentication
echo "Step 7: Configuring Pub/Sub Subscription..."

# 7a. Ensure Pub/Sub system service account can create OIDC tokens
echo "Allowing Pub/Sub service agent to create tokens..."
PUBSUB_SERVICE_ACCOUNT="service-${PROJECT_NUMBER}@gcp-sa-pubsub.iam.gserviceaccount.com"
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member="serviceAccount:$PUBSUB_SERVICE_ACCOUNT" \
  --role="roles/iam.serviceAccountTokenCreator" &>/dev/null

# 7b. Create Pub/Sub Push Invoker Service Account
INVOKER_SA_NAME="pubsub-run-invoker"
INVOKER_SA_EMAIL="${INVOKER_SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"

if gcloud iam service-accounts describe "$INVOKER_SA_EMAIL" &>/dev/null; then
  echo "Service account $INVOKER_SA_EMAIL already exists."
else
  gcloud iam service-accounts create "$INVOKER_SA_NAME" \
    --display-name="Service account for PubSub to invoke Cloud Run"
  echo "Created Service Account $INVOKER_SA_EMAIL"
fi

# 7c. Grant Pub/Sub invoker SA permissions to call Cloud Run service
echo "Granting run.invoker role to $INVOKER_SA_EMAIL on Cloud Run..."
gcloud run services add-iam-policy-binding "$SERVICE_NAME" \
  --region="$REGION" \
  --member="serviceAccount:$INVOKER_SA_EMAIL" \
  --role="roles/run.invoker" &>/dev/null

# 7d. Create/Update Pub/Sub subscription
if gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" &>/dev/null; then
  echo "Updating existing Pub/Sub subscription $SUBSCRIPTION_NAME..."
  gcloud pubsub subscriptions update "$SUBSCRIPTION_NAME" \
    --push-endpoint="$SERVICE_URL" \
    --push-auth-service-account="$INVOKER_SA_EMAIL"
else
  echo "Creating new Pub/Sub subscription $SUBSCRIPTION_NAME..."
  gcloud pubsub subscriptions create "$SUBSCRIPTION_NAME" \
    --topic="$TOPIC_NAME" \
    --push-endpoint="$SERVICE_URL" \
    --push-auth-service-account="$INVOKER_SA_EMAIL"
  echo "Created subscription $SUBSCRIPTION_NAME pushing to $SERVICE_URL"
fi

echo "================================================================="
echo " Deployment Complete!"
echo " Test by uploading files to: gs://$BUCKET_NAME"
echo " Check BigQuery dataset:      $BQ_DATASET.$BQ_TABLE"
echo "================================================================="
