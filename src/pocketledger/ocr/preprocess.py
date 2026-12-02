"""Pure in-memory image validation, EXIF normalization, and resizing for receipts."""

import io

from PIL import Image, ImageOps, UnidentifiedImageError

from pocketledger.ocr.base import OcrError, OcrImageMeta

MAX_RECEIPT_IMAGE_BYTES = 10 * 1024 * 1024
MAX_IMAGE_DIMENSION = 2000
ALLOWED_IMAGE_FORMATS = frozenset({"JPEG", "PNG", "WEBP", "BMP", "TIFF"})


def preprocess_receipt_image(image_bytes: bytes) -> tuple[bytes, OcrImageMeta]:
    """Validate, EXIF-orient, flatten to RGB, and downscale receipt bytes purely in memory."""
    if not image_bytes:
        raise OcrError("未收到收據影像內容。")
    if len(image_bytes) > MAX_RECEIPT_IMAGE_BYTES:
        raise OcrError("收據影像檔案過大（上限 10 MB）。")

    buf = io.BytesIO(image_bytes)
    try:
        with Image.open(buf) as raw_img:
            fmt = (raw_img.format or "").upper()
            if fmt not in ALLOWED_IMAGE_FORMATS:
                raise OcrError("不支援的圖片格式，請上傳 PNG、JPG 或 WEBP 收據照片。")

            oriented = ImageOps.exif_transpose(raw_img)
            if oriented.mode in ("RGBA", "LA") or (
                oriented.mode == "P" and "transparency" in oriented.info
            ):
                rgba = oriented.convert("RGBA")
                background = Image.new("RGB", rgba.size, (255, 255, 255))
                background.paste(rgba, mask=rgba.split()[3])
                rgb_img = background
            elif oriented.mode != "RGB":
                rgb_img = oriented.convert("RGB")
            else:
                rgb_img = oriented.copy()
    except OcrError:
        raise
    except (UnidentifiedImageError, OSError, ValueError) as exc:
        raise OcrError("無法解析收據圖片內容，請重新拍攝或改用清晰圖片。") from exc

    width, height = rgb_img.size
    if max(width, height) > MAX_IMAGE_DIMENSION:
        scale = MAX_IMAGE_DIMENSION / max(width, height)
        new_size = (max(1, round(width * scale)), max(1, round(height * scale)))
        rgb_img = rgb_img.resize(new_size, Image.Resampling.LANCZOS)
        width, height = rgb_img.size

    out_buf = io.BytesIO()
    rgb_img.save(out_buf, format="PNG")
    png_bytes = out_buf.getvalue()
    meta = OcrImageMeta(
        width=width,
        height=height,
        format_name=fmt,
        byte_size=len(png_bytes),
    )
    return png_bytes, meta
