import os
import pandas as pd
import streamlit as st
from google.cloud import bigquery
from google.cloud.exceptions import NotFound

# Page configuration
st.set_page_config(
    page_title="Document Processing Dashboard",
    page_icon="📄",
    layout="wide"
)

# Load configuration from environment variables
PROJECT_ID = os.getenv("GCP_PROJECT")
BQ_DATASET = os.getenv("BQ_DATASET", "document_metadata")
BQ_TABLE = os.getenv("BQ_TABLE", "processed_files")

st.title("📄 Document Pipeline Metadata Viewer")
st.markdown("This dashboard displays metadata for all documents processed by the serverless event-driven OCR pipeline.")

# Initialize BigQuery Client
@st.cache_resource
def get_bq_client():
    try:
        # If PROJECT_ID is set in env, use it, otherwise let SDK discover it
        if PROJECT_ID:
            return bigquery.Client(project=PROJECT_ID)
        return bigquery.Client()
    except Exception as e:
        st.error(f"Failed to initialize BigQuery client: {e}")
        st.info("Ensure you are authenticated by running 'gcloud auth application-default login' locally.")
        return None

client = get_bq_client()

@st.cache_data(ttl=10)  # Cache results for 10 seconds to allow rapid UI updates
def fetch_data(project, dataset, table):
    if not client:
        return pd.DataFrame()
        
    full_table_ref = f"{client.project}.{dataset}.{table}"
    query = f"""
        SELECT filename, upload_date, processed_date, tags, word_count, text_preview, file_uri
        FROM `{full_table_ref}`
        ORDER BY processed_date DESC
    """
    try:
        query_job = client.query(query)
        df = query_job.to_dataframe()
        return df
    except NotFound:
        st.warning(f"BigQuery Table `{full_table_ref}` not found. Has the pipeline processed any documents yet?")
        return pd.DataFrame()
    except Exception as e:
        st.error(f"Error querying BigQuery: {e}")
        return pd.DataFrame()

# Fetch latest data
if client:
    with st.spinner("Fetching latest data from BigQuery..."):
        df = fetch_data(client.project, BQ_DATASET, BQ_TABLE)
else:
    df = pd.DataFrame()

if not df.empty:
    # 1. Sidebar Controls
    st.sidebar.header("Filter Options")
    
    # Extract all unique tags
    all_tags = set()
    for tags_list in df['tags']:
        if isinstance(tags_list, list) or isinstance(tags_list, pd.Series):
            all_tags.update(tags_list)
        elif isinstance(tags_list, str):
            all_tags.add(tags_list)
            
    selected_tags = st.sidebar.multiselect(
        "Select Tags to Filter",
        options=sorted(list(all_tags)),
        default=[]
    )
    
    # Filter dataset
    if selected_tags:
        # Check if the row contains ANY of the selected tags
        filtered_df = df[df['tags'].apply(lambda tags: any(tag in tags for tag in selected_tags) if isinstance(tags, list) else tags in selected_tags)]
    else:
        filtered_df = df

    # 2. Key Metrics Row
    col1, col2, col3, col4 = st.columns(4)
    with col1:
        st.metric("Total Processed Documents", len(df))
    with col2:
        st.metric("Filtered Documents", len(filtered_df))
    with col3:
        avg_word_count = int(filtered_df['word_count'].mean()) if not filtered_df.empty else 0
        st.metric("Average Word Count", f"{avg_word_count:,}")
    with col4:
        # Count OCR-simulated docs
        ocr_count = filtered_df['tags'].apply(lambda t: "ocr-simulated" in t if isinstance(t, list) else False).sum()
        st.metric("OCR Simulated Docs", ocr_count)

    # 3. Main Data Table
    st.subheader("Processed Documents Metadata")
    
    # Format dates for display
    display_df = filtered_df.copy()
    display_df['upload_date'] = pd.to_datetime(display_df['upload_date']).dt.strftime('%Y-%m-%d %H:%M:%S')
    display_df['processed_date'] = pd.to_datetime(display_df['processed_date']).dt.strftime('%Y-%m-%d %H:%M:%S')
    
    # Show clean columns
    columns_to_show = ['filename', 'upload_date', 'tags', 'word_count', 'file_uri']
    st.dataframe(
        display_df[columns_to_show],
        use_container_width=True,
        column_config={
            "filename": "File Name",
            "upload_date": "Upload Date (UTC)",
            "tags": "Extracted Tags",
            "word_count": st.column_config.NumberColumn("Word Count", format="%d"),
            "file_uri": st.column_config.LinkColumn("Cloud Storage URI")
        }
    )
    
    # 4. Preview Section
    st.subheader("Document Content Preview")
    selected_doc = st.selectbox("Select a file to preview its extracted text:", options=filtered_df['filename'].unique())
    if selected_doc:
        doc_details = filtered_df[filtered_df['filename'] == selected_doc].iloc[0]
        st.info(f"**GCS URI:** {doc_details['file_uri']} | **Processed at:** {doc_details['processed_date']}")
        st.text_area("Extracted Text Preview", value=doc_details['text_preview'], height=150, disabled=True)

    # Refresh button
    if st.button("Refresh Data"):
        st.cache_data.clear()
        st.rerun()

else:
    st.info("No data available yet. Upload files to your GCS bucket to trigger the pipeline, then refresh this dashboard.")
    if st.button("Retry Connection / Refresh"):
        st.cache_data.clear()
        st.rerun()
