"""Offline CPU-only RapidOCR implementation with deskewing and two-column line grouping."""

import io
import math
import threading
from collections.abc import Sequence
from typing import Any

from PIL import Image
from rapidocr_onnxruntime import RapidOCR

from pocketledger.ocr.base import OcrBox, OcrEngine, OcrError
from pocketledger.ocr.preprocess import preprocess_receipt_image

_MIN_SKEW_DEGREES = 1.5
_MAX_SKEW_DEGREES = 35.0
_MAX_COL_OVERLAP_RATIO = 0.35


def _horizontal_overlap_ratio(a: OcrBox, b: OcrBox) -> float:
    if a.x_right is None or b.x_right is None:
        return 0.0
    overlap = min(a.x_right, b.x_right) - max(a.x_left, b.x_left)
    if overlap <= 0.0:
        return 0.0
    min_width = max(1.0, min(a.x_right - a.x_left, b.x_right - b.x_left))
    return overlap / min_width


def group_ocr_boxes_into_lines(
    boxes: Sequence[OcrBox],
    *,
    min_score: float = 0.35,
) -> list[str]:
    """Merge vertically aligned OCR text boxes without colliding overlapping columns."""
    filtered = [b for b in boxes if b.text.strip() and b.score >= min_score]
    if not filtered:
        return []

    ordered = sorted(filtered, key=lambda b: (b.y_center, b.x_left))
    rows: list[list[OcrBox]] = []
    row_centers: list[float] = []
    row_heights: list[float] = []

    for box in ordered:
        matched_idx: int | None = None
        best_dist = float("inf")
        for idx, (row_y, row_h) in enumerate(zip(row_centers, row_heights, strict=True)):
            tolerance = max(box.height, row_h, 8.0) * 0.6
            dist = abs(box.y_center - row_y)
            if dist > tolerance:
                continue
            if any(
                _horizontal_overlap_ratio(box, existing) > _MAX_COL_OVERLAP_RATIO
                for existing in rows[idx]
            ):
                continue
            if dist < best_dist:
                best_dist = dist
                matched_idx = idx

        if matched_idx is None:
            rows.append([box])
            row_centers.append(box.y_center)
            row_heights.append(box.height)
        else:
            row = rows[matched_idx]
            row.append(box)
            row_centers[matched_idx] = sum(item.y_center for item in row) / len(row)
            row_heights[matched_idx] = max(item.height for item in row)

    paired = sorted(zip(row_centers, row_heights, rows, strict=True), key=lambda item: item[0])
    med_gap = 0.0
    med_height = 0.0
    if len(paired) >= 4:
        pos_gaps = sorted(
            paired[i + 1][0] - paired[i][0]
            for i in range(len(paired) - 1)
            if paired[i + 1][0] > paired[i][0]
        )
        if pos_gaps:
            med_gap = pos_gaps[len(pos_gaps) // 2]
        heights_sorted = sorted(rh for _, rh, _ in paired)
        med_height = heights_sorted[len(heights_sorted) // 2]

    lines: list[str] = []
    for idx, (row_y, _, row) in enumerate(paired):
        if idx > 0 and med_gap > 0.0:
            gap = row_y - paired[idx - 1][0]
            if gap >= max(med_gap * 1.65, med_height * 1.4):
                lines.append("---")
        row.sort(key=lambda item: item.x_left)
        joined = "  ".join(item.text.strip() for item in row if item.text.strip())
        if joined:
            lines.append(joined)
    return lines


def _estimate_skew_angle_deg(raw_result: Sequence[Any]) -> float:
    angles: list[float] = []
    for entry in raw_result:
        if not isinstance(entry, list | tuple) or len(entry) < 3:
            continue
        poly, score_raw = entry[0], entry[2]
        if not isinstance(poly, list | tuple) or len(poly) < 4:
            continue
        try:
            score = float(score_raw)
            if score < 0.5:
                continue
            dx = float(poly[1][0]) - float(poly[0][0])
            dy = float(poly[1][1]) - float(poly[0][1])
            width = math.hypot(dx, dy)
            perp_height = math.hypot(
                float(poly[3][0]) - float(poly[0][0]),
                float(poly[3][1]) - float(poly[0][1]),
            )
        except (TypeError, ValueError, IndexError):
            continue

        if width >= max(perp_height * 2.0, 40.0):
            angle = math.degrees(math.atan2(dy, dx))
            if -_MAX_SKEW_DEGREES <= angle <= _MAX_SKEW_DEGREES:
                angles.append(angle)

    if len(angles) < 3:
        return 0.0
    angles.sort()
    return angles[len(angles) // 2]


def _deskew_png_bytes(png_bytes: bytes, angle_deg: float) -> bytes:
    with Image.open(io.BytesIO(png_bytes)) as img:
        rotated = img.rotate(
            angle_deg,
            resample=Image.Resampling.BICUBIC,
            expand=True,
            fillcolor=(255, 255, 255),
        )
        out = io.BytesIO()
        rotated.save(out, format="PNG")
        return out.getvalue()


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
    x_right = max(xs)
    y_center = sum(ys) / len(ys)
    if len(poly) >= 4:
        left_h = math.hypot(
            float(poly[3][0]) - float(poly[0][0]),
            float(poly[3][1]) - float(poly[0][1]),
        )
        right_h = math.hypot(
            float(poly[2][0]) - float(poly[1][0]),
            float(poly[2][1]) - float(poly[1][1]),
        )
        height = max(1.0, (left_h + right_h) / 2.0)
    else:
        height = max(1.0, max(ys) - min(ys))
    return OcrBox(
        text=str(text_raw),
        x_left=x_left,
        y_center=y_center,
        height=height,
        score=score,
        x_right=x_right,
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
        """Preprocess receipt bytes in memory, deskew if tilted, and group into lines."""
        png_bytes, _ = preprocess_receipt_image(image_bytes)
        try:
            ocr = self._get_ocr()
            result, _ = ocr(png_bytes)
            if result:
                skew_deg = _estimate_skew_angle_deg(result)
                if abs(skew_deg) >= _MIN_SKEW_DEGREES:
                    deskewed_png = _deskew_png_bytes(png_bytes, skew_deg)
                    deskewed_result, _ = ocr(deskewed_png)
                    if deskewed_result:
                        result = deskewed_result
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
