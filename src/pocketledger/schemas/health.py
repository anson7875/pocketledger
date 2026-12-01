"""Health check response schema."""

from typing import Literal

from pydantic import BaseModel


class HealthResponse(BaseModel):
    """Service and database readiness payload."""

    status: Literal["ok", "degraded"]
    database: Literal["ok", "error"]
    version: str
    default_currency: str
