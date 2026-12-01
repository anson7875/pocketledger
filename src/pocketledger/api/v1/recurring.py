"""Recurring Income and Expense rule JSON REST API endpoints."""

from datetime import date
from typing import Annotated, NoReturn

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from sqlalchemy.orm import Session

from pocketledger.db.session import get_db
from pocketledger.domain.errors import ConflictError, DomainError, NotFoundError, ValidationError
from pocketledger.schemas.recurring import (
    RecurringRuleCreate,
    RecurringRuleResponse,
    RecurringRuleUpdate,
    RecurringRunResponse,
)
from pocketledger.services import recurring as recurring_service

router = APIRouter(prefix="/recurring", tags=["recurring"])


def _raise_http_error(exc: DomainError) -> NoReturn:
    if isinstance(exc, NotFoundError):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from exc
    if isinstance(exc, ConflictError):
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=str(exc)) from exc
    if isinstance(exc, ValidationError):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc
    raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc


@router.get("", response_model=list[RecurringRuleResponse], summary="List recurring rules")
def list_recurring_rules_endpoint(
    db: Annotated[Session, Depends(get_db)],
    account_id: Annotated[int | None, Query()] = None,
) -> list[RecurringRuleResponse]:
    """List all configured Recurring Income and Expense rules."""
    rows = recurring_service.list_recurring_rules(db, account_id=account_id)
    return [RecurringRuleResponse.model_validate(item) for item in rows]


@router.post(
    "",
    response_model=RecurringRuleResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create a recurring income or expense rule",
)
def create_recurring_rule_endpoint(
    payload: RecurringRuleCreate,
    db: Annotated[Session, Depends(get_db)],
) -> RecurringRuleResponse:
    """Create a Recurring Rule and materialize due occurrences automatically."""
    try:
        created = recurring_service.create_recurring_rule(
            db,
            name=payload.name,
            transaction_type=payload.transaction_type,
            account_id=payload.account_id,
            category_id=payload.category_id,
            amount=payload.amount,
            frequency=payload.frequency,
            day_of_month=payload.day_of_month,
            weekday=payload.weekday,
            nth_weekday=payload.nth_weekday,
            start_on=payload.start_on,
            is_active=payload.is_active,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return RecurringRuleResponse.model_validate(created)


@router.patch(
    "/{rule_id}",
    response_model=RecurringRuleResponse,
    summary="Update a recurring rule",
)
def update_recurring_rule_endpoint(
    rule_id: int,
    payload: RecurringRuleUpdate,
    db: Annotated[Session, Depends(get_db)],
) -> RecurringRuleResponse:
    """Update schedule, amount, account/category target, or active status of a Recurring Rule."""
    try:
        updated = recurring_service.update_recurring_rule(
            db,
            rule_id,
            name=payload.name,
            transaction_type=payload.transaction_type,
            account_id=payload.account_id,
            category_id=payload.category_id,
            amount=payload.amount,
            frequency=payload.frequency,
            day_of_month=payload.day_of_month,
            weekday=payload.weekday,
            nth_weekday=payload.nth_weekday,
            start_on=payload.start_on,
            is_active=payload.is_active,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return RecurringRuleResponse.model_validate(updated)


@router.delete(
    "/{rule_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Delete a recurring rule",
)
def delete_recurring_rule_endpoint(
    rule_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> Response:
    """Delete a Recurring Rule while preserving already materialized Transactions."""
    try:
        recurring_service.delete_recurring_rule(db, rule_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post(
    "/run-due",
    response_model=RecurringRunResponse,
    summary="Materialize due recurring rules up to target date",
)
def run_due_recurring_rules_endpoint(
    db: Annotated[Session, Depends(get_db)],
    as_of: Annotated[date | None, Query()] = None,
) -> RecurringRunResponse:
    """Trigger idempotent materialization for active rules due by as_of (default today)."""
    count = recurring_service.process_due_recurring_rules(db, as_of=as_of)
    return RecurringRunResponse(transactions_created=count)
