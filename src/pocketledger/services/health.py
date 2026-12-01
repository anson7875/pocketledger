"""Health check service."""

from typing import Literal

from sqlalchemy import text
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.schemas.health import HealthResponse


def check_health(db: Session, settings: Settings) -> HealthResponse:
    """Verify database connectivity and return application readiness status."""
    db_status: Literal["ok", "error"] = "ok"
    try:
        db.execute(text("SELECT 1"))
    except SQLAlchemyError:
        db_status = "error"

    overall: Literal["ok", "degraded"] = "ok" if db_status == "ok" else "degraded"
    return HealthResponse(
        status=overall,
        database=db_status,
        version=settings.app_version,
        default_currency=settings.default_currency,
    )
