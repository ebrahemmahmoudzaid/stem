"""Upload storage and light image pre-processing."""
from __future__ import annotations

import io
import os
import uuid

from PIL import Image, ImageOps

from ..database import UPLOAD_DIR

MAX_UPLOAD_BYTES = 15 * 1024 * 1024
ALLOWED = {"image/jpeg", "image/png", "image/jpg", "image/webp", "application/octet-stream"}


class ImageError(Exception):
    pass


def normalize_image_bytes(data: bytes) -> bytes:
    """Apply EXIF orientation (phones store rotated JPEGs) and re-encode JPEG."""
    if not data:
        raise ImageError("Empty upload")
    if len(data) > MAX_UPLOAD_BYTES:
        raise ImageError("Image larger than 15 MB")
    try:
        img = Image.open(io.BytesIO(data))
        img = ImageOps.exif_transpose(img).convert("RGB")
    except Exception as exc:  # noqa: BLE001
        raise ImageError(f"Invalid image: {exc}") from exc
    max_side = 3000
    if max(img.size) > max_side:
        img.thumbnail((max_side, max_side))
    out = io.BytesIO()
    img.save(out, format="JPEG", quality=92)
    return out.getvalue()


def save_upload(data: bytes, prefix: str = "sheet") -> str:
    name = f"{prefix}_{uuid.uuid4().hex[:12]}.jpg"
    path = os.path.join(UPLOAD_DIR, name)
    with open(path, "wb") as f:
        f.write(data)
    return path
