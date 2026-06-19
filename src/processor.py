import os
import logging
from datetime import datetime
import pdfplumber

logger = logging.getLogger(__name__)

def clean_text(text):
    if not text:
        return ""
    return " ".join(text.split())

def extract_tags(text, filename):
    """
    Extracts tags based on keywords found in text or filename.
    """
    tags = []
    text_lower = text.lower() if text else ""
    filename_lower = filename.lower()
    
    # 1. Classification by document type keywords
    if "invoice" in text_lower or "invoice" in filename_lower:
        tags.extend(["invoice", "finance"])
    elif "receipt" in text_lower or "receipt" in filename_lower:
        tags.extend(["receipt", "finance"])
    elif "resume" in text_lower or "cv" in text_lower or "resume" in filename_lower or "cv" in filename_lower:
        tags.extend(["resume", "hr"])
    elif "contract" in text_lower or "agreement" in text_lower or "contract" in filename_lower or "agreement" in filename_lower:
        tags.extend(["contract", "legal"])
    elif "report" in text_lower or "report" in filename_lower:
        tags.extend(["report", "analytics"])
    
    # 2. Add file extension tag
    _, ext = os.path.splitext(filename_lower)
    if ext:
        tags.append(ext.lstrip("."))
        
    # 3. Fallback tag if empty
    if not tags:
        tags.append("document")
        
    # Remove duplicates
    return list(set(tags))

def simulate_ocr(filename):
    """
    Simulates OCR on files that do not have selectable text (like images or scanned documents).
    Provides realistic mock text based on the file name.
    """
    filename_lower = filename.lower()
    logger.info(f"Simulating OCR for {filename}")
    
    if "invoice" in filename_lower:
        mock_text = (
            "INVOICE SERVICE SYSTEM\n"
            "Invoice Number: INV-2026-9874\n"
            "Date: 2026-06-18\n"
            "Vendor: Acme Cloud Solutions Ltd.\n"
            "Client: Global Enterprise Corp.\n"
            "Total Due: $1,250.00\n"
            "Status: Unpaid"
        )
    elif "resume" in filename_lower or "cv" in filename_lower:
        mock_text = (
            "JOHN DOE - SENIOR SOFTWARE ENGINEER\n"
            "Email: john.doe@email.com | Phone: +1-555-0199\n"
            "Summary: 8+ years of experience building scalable Cloud architectures.\n"
            "Skills: Python, Go, Docker, Kubernetes, Google Cloud Platform (GCP).\n"
            "Education: BS in Computer Science."
        )
    elif "contract" in filename_lower or "agreement" in filename_lower:
        mock_text = (
            "MUTUAL NON-DISCLOSURE AGREEMENT\n"
            "This Agreement is entered into by and between Party A and Party B.\n"
            "Effective Date: June 18, 2026.\n"
            "1. Purpose: The parties wish to explore a business relationship.\n"
            "2. Confidential Info: Any proprietary data marked as confidential."
        )
    else:
        mock_text = (
            f"Simulated OCR extract for file: {filename}\n"
            f"Processed at: {datetime.utcnow().isoformat()} UTC\n"
            "This is a placeholder for scanned image or document text content."
        )
        
    return mock_text

def process_file(file_path, filename):
    """
    Processes a file at file_path:
    - If PDF: attempts to extract selectable text using pdfplumber.
    - If Image or if PDF has no text: performs simulated OCR.
    - Extracts word count, preview, tags.
    """
    logger.info(f"Processing file: {filename} at {file_path}")
    
    _, ext = os.path.splitext(filename.lower())
    extracted_text = ""
    is_scanned = False
    
    if ext == ".pdf":
        try:
            with pdfplumber.open(file_path) as pdf:
                pages_text = []
                for page in pdf.pages:
                    text = page.extract_text()
                    if text:
                        pages_text.append(text)
                extracted_text = "\n".join(pages_text).strip()
                
            if not extracted_text:
                logger.info("PDF has no selectable text. Falling back to simulated OCR.")
                is_scanned = True
                extracted_text = simulate_ocr(filename)
        except Exception as e:
            logger.error(f"Error reading PDF {filename}: {e}. Falling back to simulated OCR.")
            is_scanned = True
            extracted_text = simulate_ocr(filename)
    else:
        # Image or other unsupported text types
        is_scanned = True
        extracted_text = simulate_ocr(filename)
        
    word_count = len(extracted_text.split()) if extracted_text else 0
    text_preview = clean_text(extracted_text[:200]) + ("..." if len(extracted_text) > 200 else "")
    tags = extract_tags(extracted_text, filename)
    
    if is_scanned:
        tags.append("ocr-simulated")
    else:
        tags.append("native-pdf")
        
    metadata = {
        "filename": filename,
        "word_count": word_count,
        "text_preview": text_preview,
        "tags": tags,
        "processed_date": datetime.utcnow().isoformat()
    }
    
    logger.info(f"File processing complete. Metadata: {metadata}")
    return metadata
