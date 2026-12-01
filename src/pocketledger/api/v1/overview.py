"""Monthly Overview JSON REST API endpoint."""

from typing import Annotated, cast

from fastapi import APIRouter, Depends, HTTPException, Query, Request, status
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.session import get_db
from pocketledger.domain.errors import DomainError
from pocketledger.schemas.overview import MonthlyOverviewResponse
from pocketledger.services.overview import get_monthly_overview
from pocketledger.services.recurring import process_due_recurring_rules

router = APIRouter(prefix="/overview", tags=["overview"])


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


@router.get("", response_model=MonthlyOverviewResponse, summary="Get monthly overview")
def monthly_overview_endpoint(
    db: Annotated[Session, Depends(get_db)],
    settings: Annotated[Settings, Depends(_get_settings)],
    month: Annotated[str | None, Query()] = None,
) -> MonthlyOverviewResponse:
    """Return live total account balance and selected calendar-month summary."""
    process_due_recurring_rules(db)
    try:
        overview = get_monthly_overview(db, month=month, currency=settings.default_currency)
    except DomainError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc
    return MonthlyOverviewResponse.model_validate(overview)
