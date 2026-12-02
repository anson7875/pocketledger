"""Offline CPU-only RapidOCR implementation with two-column line grouping."""

import threading
from collections.abc import Sequence
from typing import Any

from rapidocr_onnxruntime import RapidOCR

from pocketledger.ocr.base import OcrBox, OcrEngine, OcrError
from pocketledger.ocr.preprocess import preprocess_receipt_image


def group_ocr_boxes_into_lines(
    boxes: Sequence[OcrBox],
    *,
    min_score: float = 0.35,
) -> list[str]:
    """Merge vertically aligned OCR text boxes left-to-right into single receipt lines."""
    filtered = [b for b in boxes if b.text.strip() and b.score >= min_score]
    if not filtered:
        return []

    ordered = sorted(filtered, key=lambda b: (b.y_center, b.x_left))
    rows: list[list[OcrBox]] = []
    row_centers: list[float] = []
    row_heights: list[float] = []

    for box in ordered:
        matched_idx: int | None = None
        for idx, (row_y, row_h) in enumerate(zip(row_centers, row_heights, strict=True)):
            tolerance = max(box.height, row_h, 8.0) * 0.6
            if abs(box.y_center - row_y) <= tolerance:
                matched_idx = idx
                break

        if matched_idx is None:
            rows.append([box])
            row_centers.append(box.y_center)
            row_heights.append(box.height)
        else:
            row = rows[matched_idx]
            row.append(box)
            row_centers[matched_idx] = sum(item.y_center for item in row) / len(row)
            row_heights[matched_idx] = max(item.height for item in row)

    lines: list[str] = []
    for row in rows:
        row.sort(key=lambda item: item.x_left)
        joined = "  ".join(item.text.strip() for item in row if item.text.strip())
        if joined:
            lines.append(joined)
    return lines


def _coerce_box(entry: Any) -> OcrBox | None:
    if not isinstance(entry, list | tuple) or len(entry) < 3:
        return None
    poly, text_raw, score_raw = entry[0], entry[1], entry[2]
    if not isinstance(poly, list | tuple) or not poly:
        return None
    try:
        xs = [float(pt[0]) for pt in poly]
        ys = [float(pt[1]) for pt in poly]
        score = float(score_raw)
    except (TypeError, ValueError, IndexError):
        return None
    x_left = min(xs)
    y_min = min(ys)
    y_max = max(ys)
    return OcrBox(
        text=str(text_raw),
        x_left=x_left,
        y_center=(y_min + y_max) / 2.0,
        height=max(1.0, y_max - y_min),
        score=score,
    )


class RapidOcrEngine:
    """Thread-safe local CPU OCR engine backed by RapidOCR ONNX Runtime."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._ocr: RapidOCR | None = None

    def _get_ocr(self) -> RapidOCR:
        if self._ocr is None:
            with self._lock:
                if self._ocr is None:
                    self._ocr = RapidOCR()
        return self._ocr

    def extract_text_lines(self, image_bytes: bytes) -> list[str]:
        """Preprocess receipt bytes in memory, run RapidOCR on CPU, and group into lines."""
        png_bytes, _ = preprocess_receipt_image(image_bytes)
        try:
            ocr = self._get_ocr()
            result, _ = ocr(png_bytes)
        except Exception as exc:
            raise OcrError("本地 OCR 辨識過程發生錯誤。") from exc

        if not result:
            return []

        boxes: list[OcrBox] = []
        for entry in result:
            coerced = _coerce_box(entry)
            if coerced is not None:
                boxes.append(coerced)
        return group_ocr_boxes_into_lines(boxes)


_DEFAULT_ENGINE_LOCK = threading.Lock()
_DEFAULT_ENGINE: OcrEngine | None = None


def get_default_ocr_engine() -> OcrEngine:
    """Return process-wide lazy singleton for the default offline CPU OCR engine."""
    global _DEFAULT_ENGINE
    if _DEFAULT_ENGINE is None:
        with _DEFAULT_ENGINE_LOCK:
            if _DEFAULT_ENGINE is None:
                _DEFAULT_ENGINE = RapidOcrEngine()
    return _DEFAULT_ENGINE
