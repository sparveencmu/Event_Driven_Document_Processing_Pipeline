import sys
import unittest
from unittest.mock import MagicMock, patch

# Mock pdfplumber before importing processor to avoid ImportErrors during unit test execution
mock_pdfplumber = MagicMock()
sys.modules['pdfplumber'] = mock_pdfplumber

from src import processor

class TestProcessor(unittest.TestCase):
    def test_extract_tags_invoice(self):
        tags = processor.extract_tags("invoice text", "some_file.pdf")
        self.assertIn("invoice", tags)
        self.assertIn("finance", tags)
        self.assertIn("pdf", tags)

    def test_extract_tags_resume(self):
        tags = processor.extract_tags("skills and experience", "resume.png")
        self.assertIn("resume", tags)
        self.assertIn("hr", tags)
        self.assertIn("png", tags)

    def test_simulate_ocr_invoice(self):
        text = processor.simulate_ocr("my_invoice.png")
        self.assertIn("INVOICE SERVICE SYSTEM", text)
        self.assertIn("Total Due: $1,250.00", text)

    def test_process_file_image(self):
        # Image processing should trigger simulated OCR and return metadata dictionary
        metadata = processor.process_file("/tmp/dummy.png", "my_invoice.png")
        self.assertEqual(metadata["filename"], "my_invoice.png")
        self.assertIn("invoice", metadata["tags"])
        self.assertIn("ocr-simulated", metadata["tags"])
        self.assertGreater(metadata["word_count"], 0)
        self.assertIsNotNone(metadata["processed_date"])

if __name__ == "__main__":
    unittest.main()
