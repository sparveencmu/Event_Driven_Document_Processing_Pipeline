#!/usr/bin/env bash

# End-to-End Cloud Testing Script for Event-Driven Document Pipeline
# Uploads a file to GCS and queries BigQuery for the processed metadata.

set -e

# Add Google Cloud SDK to PATH
export PATH="/Users/shaziaparveen/y/google-cloud-sdk/bin:$PATH"

# Configuration
REGION=${REGION:-"us-central1"}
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

echo "================================================================="
echo " End-to-End Pipeline Verification"
echo "================================================================="
echo "Project ID:        $PROJECT_ID"
echo "GCS Input Bucket:  gs://$BUCKET_NAME"
echo "BigQuery Target:   $PROJECT_ID.$BQ_DATASET.$BQ_TABLE"
echo "================================================================="

# Check if the bucket exists
if ! gsutil ls -b "gs://$BUCKET_NAME" &>/dev/null; then
  echo "Error: GCS Bucket gs://$BUCKET_NAME does not exist. Please run deploy.sh first."
  exit 1
fi

# Create test directory and mock documents
mkdir -p test_files
echo "Creating mock document files locally..."

# Create a mock invoice (plain text saved as .pdf, which will trigger our PDF parsing fallback / simulated OCR)
cat <<EOF > test_files/mock_invoice.pdf
ACME CORP INVOICE
Invoice ID: INV-9999
Date: 2026-06-18
Total: \$150.00
Thank you for your business!
EOF

# Create a mock resume (plain text saved as .pdf)
cat <<EOF > test_files/mock_resume.pdf
Jane Doe Resume
Software Architect
Skills: Cloud Computing, Google Cloud, Serverless
EOF

# Choose file to upload
TEST_FILE="mock_invoice.pdf"
if [ ! -z "$1" ]; then
  if [ -f "$1" ]; then
    TEST_FILE=$(basename "$1")
    cp "$1" "test_files/$TEST_FILE"
  else
    echo "Warning: Specified file '$1' not found. Using default mock_invoice.pdf"
  fi
fi

LOCAL_FILE_PATH="test_files/$TEST_FILE"
GCS_DEST_URI="gs://$BUCKET_NAME/$TEST_FILE"

echo ""
echo "Uploading $LOCAL_FILE_PATH to $GCS_DEST_URI..."
gsutil cp "$LOCAL_FILE_PATH" "$GCS_DEST_URI"

echo "Upload successful! Waiting 10 seconds for the event-driven pipeline to process..."
sleep 10

echo ""
echo "Querying BigQuery table for the latest processed documents..."
echo "---------------------------------------------------------------------------------------------------------------------"
bq query --use_legacy_sql=false \
  "SELECT filename, word_count, tags, text_preview, upload_date 
   FROM \`$PROJECT_ID.$BQ_DATASET.$BQ_TABLE\` 
   ORDER BY processed_date DESC 
   LIMIT 5"
echo "---------------------------------------------------------------------------------------------------------------------"

echo "If your document appeared above, the pipeline is working correctly!"
echo "Check Cloud Logging for the Cloud Run service if you don't see any results."
