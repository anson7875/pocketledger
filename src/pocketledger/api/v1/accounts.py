"""Accounts JSON REST API endpoints."""

from typing import Annotated, NoReturn, cast

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, status
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.session import get_db
from pocketledger.domain.errors import (
    ConflictError,
    DomainError,
    NotFoundError,
    ResourceInUseError,
    ValidationError,
)
from pocketledger.schemas.accounts import AccountCreate, AccountResponse, AccountUpdate
from pocketledger.services import accounts as account_service
from pocketledger.services.recurring import process_due_recurring_rules

router = APIRouter(prefix="/accounts", tags=["accounts"])


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


def _raise_http_error(exc: DomainError) -> NoReturn:
    if isinstance(exc, NotFoundError):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from exc
    if isinstance(exc, (ResourceInUseError, ConflictError)):
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=str(exc)) from exc
    if isinstance(exc, ValidationError):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc
    raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc


@router.get("", response_model=list[AccountResponse], summary="List accounts with live balances")
def list_accounts_endpoint(
    db: Annotated[Session, Depends(get_db)],
    include_archived: Annotated[bool, Query()] = False,
) -> list[AccountResponse]:
    """Return Accounts with live balances computed via initial_balance + inflows - outflows."""
    process_due_recurring_rules(db)
    items = account_service.list_accounts(db, include_archived=include_archived)
    return [AccountResponse.model_validate(item) for item in items]


@router.post(
    "",
    response_model=AccountResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create an account",
)
def create_account_endpoint(
    payload: AccountCreate,
    db: Annotated[Session, Depends(get_db)],
    settings: Annotated[Settings, Depends(_get_settings)],
) -> AccountResponse:
    """Create a new Cash, Bank, E-Wallet, or Credit Card Account."""
    try:
        created = account_service.create_account(
            db,
            name=payload.name,
            account_type=payload.account_type,
            initial_balance=payload.initial_balance,
            currency=payload.currency or settings.default_currency,
            is_default=payload.is_default,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return AccountResponse.model_validate(created)


@router.get("/{account_id}", response_model=AccountResponse, summary="Get a single account")
def get_account_endpoint(
    account_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> AccountResponse:
    """Fetch a single Account and its live computed balance."""
    try:
        item = account_service.get_account(db, account_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return AccountResponse.model_validate(item)


@router.patch("/{account_id}", response_model=AccountResponse, summary="Update an account")
def update_account_endpoint(
    account_id: int,
    payload: AccountUpdate,
    db: Annotated[Session, Depends(get_db)],
) -> AccountResponse:
    """Update Account attributes, default status, or archive state."""
    try:
        updated = account_service.update_account(
            db,
            account_id,
            name=payload.name,
            account_type=payload.account_type,
            initial_balance=payload.initial_balance,
            is_default=payload.is_default,
            is_archived=payload.is_archived,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return AccountResponse.model_validate(updated)


@router.post("/{account_id}/archive", response_model=AccountResponse, summary="Archive an account")
def archive_account_endpoint(
    account_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> AccountResponse:
    """Archive an Account while preserving historical transactions."""
    try:
        updated = account_service.archive_account(db, account_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return AccountResponse.model_validate(updated)


@router.post(
    "/{account_id}/unarchive", response_model=AccountResponse, summary="Unarchive an account"
)
def unarchive_account_endpoint(
    account_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> AccountResponse:
    """Restore an archived Account to active status."""
    try:
        updated = account_service.unarchive_account(db, account_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return AccountResponse.model_validate(updated)


@router.delete(
    "/{account_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Delete an unused account",
)
def delete_account_endpoint(
    account_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> Response:
    """Hard-delete an Account if unused; return 409 Conflict if referenced by Transactions."""
    try:
        account_service.delete_account(db, account_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
