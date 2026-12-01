"""Health check API endpoint."""

from typing import Annotated, cast

from fastapi import APIRouter, Depends, Request, Response, status
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.session import get_db
from pocketledger.schemas.health import HealthResponse
from pocketledger.services.health import check_health

router = APIRouter(tags=["health"])


def get_settings(request: Request) -> Settings:
    """Resolve application settings from FastAPI app state."""
    return cast(Settings, request.app.state.settings)


@router.get("/health", response_model=HealthResponse, summary="Service and database readiness")
def health_check(
    response: Response,
    db: Annotated[Session, Depends(get_db)],
    settings: Annotated[Settings, Depends(get_settings)],
) -> HealthResponse:
    """Return service readiness and SQLite database connectivity status."""
    result = check_health(db=db, settings=settings)
    if result.status != "ok":
        response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
    return result
