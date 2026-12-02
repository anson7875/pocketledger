"""Offline in-memory OCR package for PocketLedger."""

from pocketledger.ocr.base import OcrBox, OcrEngine, OcrError, OcrImageMeta
from pocketledger.ocr.preprocess import (
    ALLOWED_IMAGE_FORMATS,
    MAX_IMAGE_DIMENSION,
    MAX_RECEIPT_IMAGE_BYTES,
    preprocess_receipt_image,
)
from pocketledger.ocr.rapid_engine import (
    RapidOcrEngine,
    get_default_ocr_engine,
    group_ocr_boxes_into_lines,
)

__all__ = [
    "ALLOWED_IMAGE_FORMATS",
    "MAX_IMAGE_DIMENSION",
    "MAX_RECEIPT_IMAGE_BYTES",
    "OcrBox",
    "OcrEngine",
    "OcrError",
    "OcrImageMeta",
    "RapidOcrEngine",
    "get_default_ocr_engine",
    "group_ocr_boxes_into_lines",
    "preprocess_receipt_image",
]
