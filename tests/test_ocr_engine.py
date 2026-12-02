"""Unit and offline OCR integration tests for pocketledger.ocr."""

import io
from datetime import date
from decimal import Decimal

import pytest
from PIL import Image, ImageDraw, ImageFont

from pocketledger.domain.receipts import parse_receipt_text
from pocketledger.ocr import (
    MAX_RECEIPT_IMAGE_BYTES,
    OcrBox,
    OcrError,
    RapidOcrEngine,
    group_ocr_boxes_into_lines,
    preprocess_receipt_image,
)


def _render_receipt_png(lines: list[str]) -> bytes:
    """Render a crisp high-contrast synthetic receipt PNG purely in memory."""
    font = ImageFont.load_default(size=28)
    width = 760
    line_height = 46
    height = 80 + line_height * len(lines)
    img = Image.new("RGB", (width, height), (255, 255, 255))
    draw = ImageDraw.Draw(img)

    y = 40
    for line in lines:
        draw.text((40, y), line, fill=(0, 0, 0), font=font)
        y += line_height

    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


def test_preprocess_receipt_image_validation_exif_rgba_and_resize() -> None:
    with pytest.raises(OcrError):
        preprocess_receipt_image(b"")

    with pytest.raises(OcrError):
        preprocess_receipt_image(b"x" * (MAX_RECEIPT_IMAGE_BYTES + 1))

    with pytest.raises(OcrError):
        preprocess_receipt_image(b"not an image at all")

    # Unsupported format (GIF) must be rejected cleanly
    gif_buf = io.BytesIO()
    Image.new("RGB", (40, 40), (255, 255, 255)).save(gif_buf, format="GIF")
    with pytest.raises(OcrError):
        preprocess_receipt_image(gif_buf.getvalue())

    # Oversized RGBA image flattens onto white and scales down to max 2000px
    rgba = Image.new("RGBA", (2400, 1200), (255, 255, 255, 128))
    rgba_buf = io.BytesIO()
    rgba.save(rgba_buf, format="PNG")
    png_out, meta = preprocess_receipt_image(rgba_buf.getvalue())
    assert meta.width == 2000
    assert meta.height == 1000
    assert meta.format_name == "PNG"
    with Image.open(io.BytesIO(png_out)) as check_img:
        assert check_img.mode == "RGB"
        assert check_img.size == (2000, 1000)

    # EXIF Orientation=6 rotates 200x400 image cleanly in memory
    portrait_source = Image.new("RGB", (400, 200), (255, 255, 255))
    exif = Image.Exif()
    exif[274] = 6  # Orientation: Rotate 90 CW (270 CCW in raw coords)
    jpg_buf = io.BytesIO()
    portrait_source.save(jpg_buf, format="JPEG", exif=exif.tobytes())
    _, exif_meta = preprocess_receipt_image(jpg_buf.getvalue())
    assert (exif_meta.width, exif_meta.height) == (200, 400)


def test_group_ocr_boxes_into_lines_merges_two_column_rows_and_filters_noise() -> None:
    boxes = [
        OcrBox(text="HK$ 107.50", x_left=320.0, y_center=102.0, height=20.0, score=0.95),
        OcrBox(text="TOTAL", x_left=20.0, y_center=100.0, height=20.0, score=0.98),
        OcrBox(text="NOISE", x_left=50.0, y_center=80.0, height=18.0, score=0.12),
        OcrBox(text="WELLCOME", x_left=40.0, y_center=25.0, height=24.0, score=0.99),
        OcrBox(text="28.50", x_left=340.0, y_center=62.0, height=20.0, score=0.92),
        OcrBox(text="LEMON TEA", x_left=20.0, y_center=60.0, height=20.0, score=0.96),
    ]
    lines = group_ocr_boxes_into_lines(boxes)
    assert lines == [
        "WELLCOME",
        "LEMON TEA  28.50",
        "TOTAL  HK$ 107.50",
    ]


def test_rapid_ocr_engine_extracts_synthetic_receipt_offline_and_parses_total() -> None:
    png_bytes = _render_receipt_png(
        [
            "WELLCOME SUPERMARKET",
            "DATE: 02/12/2026",
            "APPLE FUJI           25.00",
            "FRESH MILK           32.50",
            "TOTAL                57.50",
        ]
    )
    engine = RapidOcrEngine()
    lines = engine.extract_text_lines(png_bytes)
    assert lines, "Expected RapidOCR to extract lines from synthetic PNG"

    parsed = parse_receipt_text(lines)
    assert parsed.merchant == "惠康 Wellcome"
    assert parsed.occurred_on == date(2026, 12, 2)
    assert parsed.total_amount == Decimal("57.50")


def test_group_ocr_boxes_prevents_column_overlap_and_emits_section_divider() -> None:
    boxes = [
        OcrBox(text="ITEM A", x_left=20.0, x_right=180.0, y_center=40.0, height=16.0, score=0.95),
        OcrBox(text="20.00", x_left=260.0, x_right=310.0, y_center=42.0, height=16.0, score=0.95),
        OcrBox(text="ITEM B", x_left=20.0, x_right=180.0, y_center=56.0, height=16.0, score=0.95),
        OcrBox(text="30.00", x_left=260.0, x_right=310.0, y_center=58.0, height=16.0, score=0.95),
        OcrBox(text="ITEM C", x_left=20.0, x_right=180.0, y_center=72.0, height=16.0, score=0.95),
        OcrBox(text="10.00", x_left=260.0, x_right=310.0, y_center=74.0, height=16.0, score=0.95),
        # Close stacked labels in the same left column must NOT collapse into one line
        OcrBox(text="TOTAL", x_left=20.0, x_right=110.0, y_center=106.0, height=16.0, score=0.95),
        OcrBox(text="PAYABLE", x_left=20.0, x_right=120.0, y_center=115.0, height=16.0, score=0.95),
        OcrBox(text="60.00", x_left=260.0, x_right=310.0, y_center=108.0, height=16.0, score=0.95),
    ]
    lines = group_ocr_boxes_into_lines(boxes)
    assert "---" in lines
    divider_idx = lines.index("---")
    assert divider_idx == 3
    assert "TOTAL  60.00" in lines[divider_idx + 1 :]
    assert "PAYABLE" in lines[divider_idx + 1 :]


def test_rapid_ocr_engine_deskews_tilted_receipt_image_offline() -> None:
    font = ImageFont.load_default(size=28)
    img = Image.new("RGB", (760, 420), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    draw.text((40, 35), "WELLCOME SUPERMARKET", fill=(0, 0, 0), font=font)
    draw.text((40, 85), "APPLE FUJI               25.00", fill=(0, 0, 0), font=font)
    draw.text((40, 125), "FRESH MILK               32.50", fill=(0, 0, 0), font=font)
    # Leave a visible section gap before the total
    draw.text((40, 215), "TOTAL                    57.50", fill=(0, 0, 0), font=font)

    tilted = img.rotate(
        -9.0,
        resample=Image.Resampling.BICUBIC,
        expand=True,
        fillcolor=(255, 255, 255),
    )
    buf = io.BytesIO()
    tilted.save(buf, format="PNG")

    engine = RapidOcrEngine()
    lines = engine.extract_text_lines(buf.getvalue())
    parsed = parse_receipt_text(lines)

    assert parsed.merchant == "惠康 Wellcome"
    assert parsed.total_amount == Decimal("57.50")
    assert all("TOTAL" not in item.description.upper() for item in parsed.items)
