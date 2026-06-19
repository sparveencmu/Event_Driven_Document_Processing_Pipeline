#!/usr/bin/env bash

# Local Testing Script for Flask App

PORT=${PORT:-8080}
LOCAL_URL="http://localhost:${PORT}"

# Check if the Flask app is running
if ! curl -s "${LOCAL_URL}" &>/dev/null && [ $? -ne 52 ]; then
  echo "Warning: Flask app does not seem to be running on ${LOCAL_URL}."
  echo "Please start the app in another terminal window using:"
  echo "  python -m src.app"
  echo "or by running the docker container locally."
  echo ""
  read -p "Press Enter to try sending the request anyway, or Ctrl+C to abort..."
fi

# Define test inputs
TEST_BUCKET=${1:-"my-test-bucket"}
TEST_FILE=${2:-"sample_invoice.pdf"}

echo "Preparing mock Pub/Sub event for:"
echo "  Bucket: $TEST_BUCKET"
echo "  File:   $TEST_FILE"
echo ""

# Create GCS event JSON payload
GCS_EVENT_JSON="{\"bucket\": \"$TEST_BUCKET\", \"name\": \"$TEST_FILE\", \"timeCreated\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"

# Base64 encode the GCS event
if [[ "$OSTYPE" == "darwin"* ]]; then
  DATA_BASE64=$(echo -n "$GCS_EVENT_JSON" | base64)
else
  DATA_BASE64=$(echo -n "$GCS_EVENT_JSON" | base64 -w 0)
fi

# Build Pub/Sub push notification envelope
PUBSUB_ENVELOPE=$(cat <<EOF
{
  "message": {
    "attributes": {
      "eventType": "OBJECT_FINALIZE",
      "bucketId": "$TEST_BUCKET",
      "objectId": "$TEST_FILE",
      "eventTime": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    },
    "data": "$DATA_BASE64",
    "messageId": "mock-message-id-12345",
    "publishTime": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  }
}
EOF
)

echo "Sending mock Pub/Sub request to ${LOCAL_URL}..."
echo "--------------------------------------------------------"
RESPONSE=$(curl -s -w "\nHTTP_STATUS:%{http_code}" \
  -H "Content-Type: application/json" \
  -d "$PUBSUB_ENVELOPE" \
  "${LOCAL_URL}/")

echo "Response from server:"
echo "$RESPONSE"
echo "--------------------------------------------------------"
echo "Done."
