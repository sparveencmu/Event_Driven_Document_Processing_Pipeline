import os
import logging
from google.cloud import bigquery
from google.cloud.exceptions import NotFound

logger = logging.getLogger(__name__)

# Load config from environment variables with sensible defaults
DATASET_NAME = os.getenv("BQ_DATASET", "document_metadata")
TABLE_NAME = os.getenv("BQ_TABLE", "processed_files")

_client = None

def get_bq_client():
    global _client
    if _client is None:
        _client = bigquery.Client()
    return _client

def initialize_bq():
    """
    Ensures that the BigQuery dataset and table exist.
    Creates them if they do not exist.
    """
    client = get_bq_client()
    project = client.project
    dataset_ref = bigquery.DatasetReference(project, DATASET_NAME)
    table_ref = dataset_ref.table(TABLE_NAME)
    
    # 1. Ensure Dataset Exists
    try:
        client.get_dataset(dataset_ref)
        logger.info(f"BigQuery dataset {project}.{DATASET_NAME} already exists.")
    except NotFound:
        logger.info(f"BigQuery dataset {project}.{DATASET_NAME} not found. Creating...")
        dataset = bigquery.Dataset(dataset_ref)
        dataset.location = os.getenv("BQ_LOCATION", "US")
        client.create_dataset(dataset, timeout=30)
        logger.info(f"Created dataset {project}.{DATASET_NAME}")
        
    # 2. Ensure Table Exists
    schema = [
        bigquery.SchemaField("filename", "STRING", mode="NULLABLE"),
        bigquery.SchemaField("file_uri", "STRING", mode="NULLABLE"),
        bigquery.SchemaField("upload_date", "TIMESTAMP", mode="NULLABLE"),
        bigquery.SchemaField("processed_date", "TIMESTAMP", mode="NULLABLE"),
        bigquery.SchemaField("tags", "STRING", mode="REPEATED"),
        bigquery.SchemaField("word_count", "INTEGER", mode="NULLABLE"),
        bigquery.SchemaField("text_preview", "STRING", mode="NULLABLE"),
    ]
    
    try:
        client.get_table(table_ref)
        logger.info(f"BigQuery table {project}.{DATASET_NAME}.{TABLE_NAME} already exists.")
    except NotFound:
        logger.info(f"BigQuery table {project}.{DATASET_NAME}.{TABLE_NAME} not found. Creating...")
        table = bigquery.Table(table_ref, schema=schema)
        client.create_table(table, timeout=30)
        logger.info(f"Created table {project}.{DATASET_NAME}.{TABLE_NAME}")

def stream_metadata(row_data):
    """
    Streams a single row of metadata into BigQuery.
    row_data should be a dictionary matching the table schema.
    """
    client = get_bq_client()
    project = client.project
    dataset_ref = bigquery.DatasetReference(project, DATASET_NAME)
    table_ref = dataset_ref.table(TABLE_NAME)
    
    logger.info(f"Streaming row to BigQuery {project}.{DATASET_NAME}.{TABLE_NAME}: {row_data}")
    
    # stream row
    errors = client.insert_rows_json(table_ref, [row_data])
    if errors:
        logger.error(f"Failed to stream row to BigQuery: {errors}")
        raise RuntimeError(f"BigQuery streaming errors: {errors}")
        
    logger.info("Successfully streamed metadata to BigQuery.")
    return True
