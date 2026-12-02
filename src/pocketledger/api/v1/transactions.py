"""Transactions JSON REST API endpoints."""

from typing import Annotated, NoReturn, cast

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, status
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.models import TransactionType
from pocketledger.db.session import get_db
from pocketledger.domain.errors import ConflictError, DomainError, NotFoundError, ValidationError
from pocketledger.schemas.transactions import (
    QuickEntryRequest,
    QuickParseRequest,
    QuickParseResponse,
    TransactionCreate,
    TransactionResponse,
    TransactionUpdate,
)
from pocketledger.services import quick_entry as quick_entry_service
from pocketledger.services import transactions as tx_service
from pocketledger.services.recurring import process_due_recurring_rules

router = APIRouter(prefix="/transactions", tags=["transactions"])


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


def _raise_http_error(exc: DomainError) -> NoReturn:
    if isinstance(exc, NotFoundError):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from exc
    if isinstance(exc, ConflictError):
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=str(exc)) from exc
    if isinstance(exc, ValidationError):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc
    raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc


@router.get("", response_model=list[TransactionResponse], summary="List personal transactions")
def list_transactions_endpoint(
    db: Annotated[Session, Depends(get_db)],
    month: Annotated[str | None, Query()] = None,
    transaction_type: Annotated[TransactionType | None, Query()] = None,
    category_id: Annotated[int | None, Query()] = None,
    account_id: Annotated[int | None, Query()] = None,
) -> list[TransactionResponse]:
    """List personal Transactions filtered by month, type, Category, and Account."""
    process_due_recurring_rules(db)
    try:
        rows = tx_service.list_transactions(
            db,
            month=month,
            transaction_type=transaction_type,
            category_id=category_id,
            account_id=account_id,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return [TransactionResponse.model_validate(item) for item in rows]


@router.post(
    "",
    response_model=TransactionResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create a personal transaction",
)
def create_transaction_endpoint(
    payload: TransactionCreate,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> TransactionResponse:
    """Create an Expense, Income, or Transfer Transaction."""
    settings = _get_settings(request)
    try:
        created = tx_service.create_transaction(
            db,
            transaction_type=payload.transaction_type,
            account_id=payload.account_id,
            to_account_id=payload.to_account_id,
            to_amount=payload.to_amount,
            category_id=payload.category_id,
            amount=payload.amount,
            occurred_on=payload.occurred_on,
            note=payload.note,
            base_currency=settings.default_currency,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return TransactionResponse.model_validate(created)


@router.post(
    "/quick-parse",
    response_model=QuickParseResponse,
    summary="Preview parsed Quick Entry text without saving",
)
def quick_parse_endpoint(
    payload: QuickParseRequest,
    db: Annotated[Session, Depends(get_db)],
) -> QuickParseResponse:
    """Parse Quick Entry shorthand and resolve Account and Category without side effects."""
    try:
        preview = quick_entry_service.preview_quick_entry(db, payload.text)
    except DomainError as exc:
        _raise_http_error(exc)
    return QuickParseResponse.model_validate(preview)


@router.post(
    "/quick",
    response_model=TransactionResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create a transaction from Quick Entry text",
)
def quick_create_endpoint(
    payload: QuickEntryRequest,
    db: Annotated[Session, Depends(get_db)],
) -> TransactionResponse:
    """Parse Quick Entry shorthand, auto-create unknown #Category, and persist Transaction."""
    try:
        created = quick_entry_service.create_quick_entry(
            db, payload.text, occurred_on=payload.occurred_on
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return TransactionResponse.model_validate(created)


@router.get(
    "/{transaction_id}",
    response_model=TransactionResponse,
    summary="Get a single transaction",
)
def get_transaction_endpoint(
    transaction_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> TransactionResponse:
    """Fetch a single Transaction by ID."""
    try:
        item = tx_service.get_transaction(db, transaction_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return TransactionResponse.model_validate(item)


@router.patch(
    "/{transaction_id}",
    response_model=TransactionResponse,
    summary="Update a transaction",
)
def update_transaction_endpoint(
    transaction_id: int,
    payload: TransactionUpdate,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> TransactionResponse:
    """Update an existing Transaction."""
    settings = _get_settings(request)
    try:
        updated = tx_service.update_transaction(
            db,
            transaction_id,
            transaction_type=payload.transaction_type,
            account_id=payload.account_id,
            to_account_id=payload.to_account_id,
            to_amount=payload.to_amount,
            category_id=payload.category_id,
            amount=payload.amount,
            occurred_on=payload.occurred_on,
            note=payload.note,
            base_currency=settings.default_currency,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return TransactionResponse.model_validate(updated)


@router.delete(
    "/{transaction_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Delete a transaction",
)
def delete_transaction_endpoint(
    transaction_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> Response:
    """Delete a personal Transaction by ID."""
    try:
        tx_service.delete_transaction(db, transaction_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
