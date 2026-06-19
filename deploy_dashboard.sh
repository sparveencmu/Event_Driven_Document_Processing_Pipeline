#!/usr/bin/env bash

# Exit on any error
set -e

# Add Google Cloud SDK to PATH
export PATH="/Users/shaziaparveen/y/google-cloud-sdk/bin:$PATH"

# Configuration variables
REGION=${REGION:-"us-central1"}
DASHBOARD_SERVICE_NAME=${DASHBOARD_SERVICE_NAME:-"document-dashboard"}
RUNNER_SA_NAME="doc-processor-runner"

# Get GCP Project ID
PROJECT_ID=$(gcloud config get-value project 2>/dev/null)
if [ -z "$PROJECT_ID" ]; then
  echo "Error: Could not retrieve active GCP Project ID."
  echo "Please run 'gcloud config set project [PROJECT_ID]' first."
  exit 1
fi

RUNNER_SA_EMAIL="${RUNNER_SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"

echo "================================================================="
echo " Deploying Streamlit Metadata Dashboard to Cloud Run"
echo "================================================================="
echo "Project ID:        $PROJECT_ID"
echo "Region:            $REGION"
echo "Dashboard Service: $DASHBOARD_SERVICE_NAME"
echo "Service Account:   $RUNNER_SA_EMAIL"
echo "================================================================="

# Ensure the runner service account exists
if ! gcloud iam service-accounts describe "$RUNNER_SA_EMAIL" &>/dev/null; then
  echo "Error: Service account $RUNNER_SA_EMAIL does not exist."
  echo "Please run deploy.sh first to provision the infrastructure and service account."
  exit 1
fi

# Build and Deploy the Streamlit application to Cloud Run
echo "Preparing Dockerfile for build compatibility..."
# Set trap to ensure Dockerfiles are restored on exit/failure
trap 'mv Dockerfile Dockerfile.streamlit 2>/dev/null || true; mv Dockerfile.backend Dockerfile 2>/dev/null || true' EXIT

mv Dockerfile Dockerfile.backend
mv Dockerfile.streamlit Dockerfile

echo "Building container image using Cloud Build..."
IMAGE_URI="${REGION}-docker.pkg.dev/${PROJECT_ID}/cloud-run-source-deploy/${DASHBOARD_SERVICE_NAME}:latest"

gcloud builds submit --tag "$IMAGE_URI" .

# Restore original Dockerfiles
mv Dockerfile Dockerfile.streamlit
mv Dockerfile.backend Dockerfile
trap - EXIT  # Clear the trap

echo "Deploying container to Cloud Run..."
gcloud run deploy "$DASHBOARD_SERVICE_NAME" \
  --image "$IMAGE_URI" \
  --region "$REGION" \
  --service-account "$RUNNER_SA_EMAIL" \
  --allow-unauthenticated \
  --set-env-vars="GCP_PROJECT=$PROJECT_ID"

# Get URL of the deployed dashboard
DASHBOARD_URL=$(gcloud run services describe "$DASHBOARD_SERVICE_NAME" --region="$REGION" --format='value(status.url)')

echo "================================================================="
echo " Deployment Complete!"
echo " Access the live dashboard here: $DASHBOARD_URL"
echo "================================================================="
