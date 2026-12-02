"""Protocols and value objects for pluggable offline receipt OCR engines."""

from dataclasses import dataclass
from typing import Protocol

from pocketledger.domain.errors import DomainError


class OcrError(DomainError):
    """Raised when an uploaded receipt image cannot be decoded or OCR-processed."""


@dataclass(frozen=True, slots=True)
class OcrImageMeta:
    """In-memory metadata describing a validated and normalized receipt image."""

    width: int
    height: int
    format_name: str
    byte_size: int


@dataclass(frozen=True, slots=True)
class OcrBox:
    """Single detected text region with spatial pixel layout coordinates (non-monetary)."""

    text: str
    x_left: float
    y_center: float
    height: float
    score: float
    x_right: float | None = None


class OcrEngine(Protocol):
    """Abstract interface for offline local receipt OCR engines."""

    def extract_text_lines(self, image_bytes: bytes) -> list[str]:
        """Decode image bytes purely in memory and return top-to-bottom ordered text lines."""
        ...
