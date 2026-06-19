#!/usr/bin/env bash

# Exit on error
set -e

# Add Google Cloud SDK to PATH
export PATH="/Users/shaziaparveen/y/google-cloud-sdk/bin:$PATH"

# Configuration variables
REGION=${REGION:-"us-central1"}
SERVICE_NAME=${SERVICE_NAME:-"document-processor"}
DASHBOARD_SERVICE_NAME=${DASHBOARD_SERVICE_NAME:-"document-dashboard"}
TOPIC_NAME=${TOPIC_NAME:-"document-uploads"}
SUBSCRIPTION_NAME=${SUBSCRIPTION_NAME:-"document-processor-sub"}
BQ_DATASET=${BQ_DATASET:-"document_metadata"}
RUN_SA_NAME="doc-processor-runner"
INVOKER_SA_NAME="pubsub-run-invoker"

# Get GCP Project ID
PROJECT_ID=$(gcloud config get-value project 2>/dev/null)
if [ -z "$PROJECT_ID" ]; then
  echo "Error: Could not retrieve active GCP Project ID."
  echo "Please run 'gcloud config set project [PROJECT_ID]' first."
  exit 1
fi

BUCKET_NAME=${BUCKET_NAME:-"${PROJECT_ID}-document-uploads"}

echo "================================================================="
echo " Cleaning Up Serverless Document Pipeline Resources"
echo "================================================================="
echo "Project ID:        $PROJECT_ID"
echo "Region:            $REGION"
echo "GCS Bucket:        gs://$BUCKET_NAME"
echo "Pub/Sub Topic:     $TOPIC_NAME"
echo "Pub/Sub Sub:       $SUBSCRIPTION_NAME"
echo "Cloud Run API:     $SERVICE_NAME"
echo "Cloud Run UI:      $DASHBOARD_SERVICE_NAME"
echo "BigQuery Dataset:  $BQ_DATASET"
echo "================================================================="
echo ""
read -p "Are you sure you want to delete all the resources listed above? (y/N): " CONFIRM
if [[ ! "$CONFIRM" =~ ^[Yy]$ ]]; then
  echo "Cleanup cancelled."
  exit 0
fi

# 1. Delete GCS Bucket
echo "1. Deleting GCS Bucket gs://$BUCKET_NAME..."
if gsutil ls -b "gs://$BUCKET_NAME" &>/dev/null; then
  gsutil rm -r "gs://$BUCKET_NAME"
  echo "Deleted GCS Bucket gs://$BUCKET_NAME"
else
  echo "GCS Bucket gs://$BUCKET_NAME not found."
fi

# 2. Delete Pub/Sub Push Subscription
echo "2. Deleting Pub/Sub Subscription $SUBSCRIPTION_NAME..."
if gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" &>/dev/null; then
  gcloud pubsub subscriptions delete "$SUBSCRIPTION_NAME" --quiet
  echo "Deleted Pub/Sub Subscription $SUBSCRIPTION_NAME"
else
  echo "Pub/Sub Subscription $SUBSCRIPTION_NAME not found."
fi

# 3. Delete Pub/Sub Topic
echo "3. Deleting Pub/Sub Topic $TOPIC_NAME..."
if gcloud pubsub topics describe "$TOPIC_NAME" &>/dev/null; then
  gcloud pubsub topics delete "$TOPIC_NAME" --quiet
  echo "Deleted Pub/Sub Topic $TOPIC_NAME"
else
  echo "Pub/Sub Topic $TOPIC_NAME not found."
fi

# 4. Delete Cloud Run Services
echo "4. Deleting Cloud Run services..."
if gcloud run services describe "$SERVICE_NAME" --region="$REGION" &>/dev/null; then
  gcloud run services delete "$SERVICE_NAME" --region="$REGION" --quiet
  echo "Deleted Cloud Run service $SERVICE_NAME"
else
  echo "Cloud Run service $SERVICE_NAME not found."
fi

if gcloud run services describe "$DASHBOARD_SERVICE_NAME" --region="$REGION" &>/dev/null; then
  gcloud run services delete "$DASHBOARD_SERVICE_NAME" --region="$REGION" --quiet
  echo "Deleted Cloud Run service $DASHBOARD_SERVICE_NAME"
else
  echo "Cloud Run service $DASHBOARD_SERVICE_NAME not found."
fi

# 5. Delete Service Accounts
echo "5. Deleting Service Accounts..."
RUN_SA_EMAIL="${RUN_SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"
INVOKER_SA_EMAIL="${INVOKER_SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"

if gcloud iam service-accounts describe "$RUN_SA_EMAIL" &>/dev/null; then
  gcloud iam service-accounts delete "$RUN_SA_EMAIL" --quiet
  echo "Deleted Service Account $RUN_SA_EMAIL"
else
  echo "Service Account $RUN_SA_EMAIL not found."
fi

if gcloud iam service-accounts describe "$INVOKER_SA_EMAIL" &>/dev/null; then
  gcloud iam service-accounts delete "$INVOKER_SA_EMAIL" --quiet
  echo "Deleted Service Account $INVOKER_SA_EMAIL"
else
  echo "Service Account $INVOKER_SA_EMAIL not found."
fi

# 6. Delete BigQuery Dataset
echo "6. Deleting BigQuery Dataset $BQ_DATASET (and all tables)..."
if bq show --dataset "$PROJECT_ID:$BQ_DATASET" &>/dev/null; then
  bq rm -r -f -d "$PROJECT_ID:$BQ_DATASET"
  echo "Deleted BigQuery Dataset $BQ_DATASET"
else
  echo "BigQuery Dataset $BQ_DATASET not found."
fi

# 7. Delete Artifact Registry Repository
echo "7. Deleting Artifact Registry container repository..."
if gcloud artifacts repositories describe cloud-run-source-deploy --location="$REGION" &>/dev/null; then
  gcloud artifacts repositories delete cloud-run-source-deploy --location="$REGION" --quiet
  echo "Deleted Artifact Registry repository cloud-run-source-deploy"
else
  echo "Artifact Registry repository cloud-run-source-deploy not found."
fi

echo "================================================================="
echo " Cleanup Complete! All pipeline resources have been deleted."
echo "================================================================="
