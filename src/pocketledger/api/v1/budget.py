"""JSON REST API endpoints for Monthly Budget configuration."""

from typing import Annotated, cast

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.session import get_db
from pocketledger.domain.errors import DomainError
from pocketledger.schemas.budget import BudgetResponse, BudgetUpdate
from pocketledger.services import budget as budget_service

router = APIRouter(prefix="/budget", tags=["budget"])


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


@router.get("", response_model=BudgetResponse, summary="Get current Monthly Budget")
def get_budget_endpoint(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> BudgetResponse:
    """Return the configured Monthly Budget amount (or null if unset)."""
    settings = _get_settings(request)
    return BudgetResponse(
        amount=budget_service.get_monthly_budget(db),
        currency=settings.default_currency,
    )


@router.put("", response_model=BudgetResponse, summary="Set or clear Monthly Budget")
def update_budget_endpoint(
    payload: BudgetUpdate,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> BudgetResponse:
    """Set a positive Monthly Budget or pass amount=null to clear it."""
    settings = _get_settings(request)
    try:
        if payload.amount is None:
            budget_service.clear_monthly_budget(db)
            updated = None
        else:
            updated = budget_service.set_monthly_budget(db, payload.amount)
    except DomainError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc
    return BudgetResponse(amount=updated, currency=settings.default_currency)
