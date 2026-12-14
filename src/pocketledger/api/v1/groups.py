"""Split Groups, Group Members, and Group Expenses JSON REST API endpoints."""

from typing import Annotated, NoReturn, cast

from fastapi import APIRouter, Depends, HTTPException, Request, Response, status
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
from pocketledger.domain.splitting import SplitInput
from pocketledger.schemas.groups import (
    GroupExpenseCreate,
    GroupExpenseResponse,
    GroupExpenseUpdate,
    GroupMemberCreate,
    GroupMemberResponse,
    GroupMemberUpdate,
    GroupSettlementOverviewResponse,
    SettlementRecordCreate,
    SettlementRecordResponse,
    SplitGroupCreate,
    SplitGroupDetailResponse,
    SplitGroupSummaryResponse,
    SplitGroupUpdate,
)
from pocketledger.services import groups as group_service
from pocketledger.services import settlements as settlement_service

router = APIRouter(prefix="/groups", tags=["groups"])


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


@router.get("", response_model=list[SplitGroupSummaryResponse], summary="List split groups")
def list_groups_endpoint(
    db: Annotated[Session, Depends(get_db)],
) -> list[SplitGroupSummaryResponse]:
    """List all Split Groups with member and expense summaries."""
    return [
        SplitGroupSummaryResponse.model_validate(item) for item in group_service.list_groups(db)
    ]


@router.post(
    "",
    response_model=SplitGroupDetailResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create a split group",
)
def create_group_endpoint(
    payload: SplitGroupCreate,
    db: Annotated[Session, Depends(get_db)],
    settings: Annotated[Settings, Depends(_get_settings)],
) -> SplitGroupDetailResponse:
    """Create a Split Group with automatic Self Member and optional friends."""
    try:
        created = group_service.create_group(
            db,
            name=payload.name,
            member_names=payload.member_names,
            self_name=payload.self_name,
            currency=payload.currency or settings.default_currency,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return SplitGroupDetailResponse.model_validate(created)


@router.get(
    "/{group_id}",
    response_model=SplitGroupDetailResponse,
    summary="Get split group details",
)
def get_group_endpoint(
    group_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> SplitGroupDetailResponse:
    """Fetch a Split Group with members and Group Expenses."""
    try:
        detail = group_service.get_group(db, group_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return SplitGroupDetailResponse.model_validate(detail)


@router.patch(
    "/{group_id}",
    response_model=SplitGroupDetailResponse,
    summary="Rename a split group",
)
def update_group_endpoint(
    group_id: int,
    payload: SplitGroupUpdate,
    db: Annotated[Session, Depends(get_db)],
) -> SplitGroupDetailResponse:
    """Rename an existing Split Group."""
    try:
        updated = group_service.rename_group(db, group_id, name=payload.name)
    except DomainError as exc:
        _raise_http_error(exc)
    return SplitGroupDetailResponse.model_validate(updated)


@router.delete(
    "/{group_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Delete a split group",
)
def delete_group_endpoint(
    group_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> Response:
    """Delete a Split Group and its expenses/members."""
    try:
        group_service.delete_group(db, group_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post(
    "/{group_id}/members",
    response_model=GroupMemberResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Add a group member",
)
def add_member_endpoint(
    group_id: int,
    payload: GroupMemberCreate,
    db: Annotated[Session, Depends(get_db)],
) -> GroupMemberResponse:
    """Add a named Group Member to a Split Group."""
    try:
        created = group_service.add_member(db, group_id, name=payload.name)
    except DomainError as exc:
        _raise_http_error(exc)
    return GroupMemberResponse.model_validate(created)


@router.patch(
    "/{group_id}/members/{member_id}",
    response_model=GroupMemberResponse,
    summary="Rename a group member",
)
def rename_member_endpoint(
    group_id: int,
    member_id: int,
    payload: GroupMemberUpdate,
    db: Annotated[Session, Depends(get_db)],
) -> GroupMemberResponse:
    """Rename a Group Member (including Self Member)."""
    try:
        updated = group_service.rename_member(db, group_id, member_id, name=payload.name)
    except DomainError as exc:
        _raise_http_error(exc)
    return GroupMemberResponse.model_validate(updated)


@router.delete(
    "/{group_id}/members/{member_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Delete an unused group member",
)
def delete_member_endpoint(
    group_id: int,
    member_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> Response:
    """Remove an unused non-self Group Member."""
    try:
        group_service.delete_member(db, group_id, member_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post(
    "/{group_id}/expenses",
    response_model=GroupExpenseResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create a group expense",
)
def create_group_expense_endpoint(
    group_id: int,
    payload: GroupExpenseCreate,
    db: Annotated[Session, Depends(get_db)],
) -> GroupExpenseResponse:
    """Record a Group Expense and compute per-member Expense Splits."""
    try:
        created = group_service.create_group_expense(
            db,
            group_id,
            payer_member_id=payload.payer_member_id,
            description=payload.description,
            total_amount=payload.total_amount,
            currency=payload.currency,
            fx_rate=payload.fx_rate,
            group_amount=payload.group_amount,
            split_mode=payload.split_mode,
            rounding_mode=payload.rounding_mode,
            splits=[
                SplitInput(
                    member_id=item.member_id,
                    exact_amount=item.exact_amount,
                    shares=item.shares,
                )
                for item in payload.splits
            ],
            occurred_on=payload.occurred_on,
            sync_personal_share=payload.sync_personal_share,
            personal_account_id=payload.personal_account_id,
            personal_category_id=payload.personal_category_id,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return GroupExpenseResponse.model_validate(created)


@router.patch(
    "/{group_id}/expenses/{expense_id}",
    response_model=GroupExpenseResponse,
    summary="Update a group expense",
)
def update_group_expense_endpoint(
    group_id: int,
    expense_id: int,
    payload: GroupExpenseUpdate,
    db: Annotated[Session, Depends(get_db)],
) -> GroupExpenseResponse:
    """Update a Group Expense and recompute Expense Splits."""
    try:
        updated = group_service.update_group_expense(
            db,
            group_id,
            expense_id,
            payer_member_id=payload.payer_member_id,
            description=payload.description,
            total_amount=payload.total_amount,
            currency=payload.currency,
            fx_rate=payload.fx_rate,
            group_amount=payload.group_amount,
            split_mode=payload.split_mode,
            rounding_mode=payload.rounding_mode,
            splits=(
                [
                    SplitInput(
                        member_id=item.member_id,
                        exact_amount=item.exact_amount,
                        shares=item.shares,
                    )
                    for item in payload.splits
                ]
                if payload.splits is not None
                else None
            ),
            occurred_on=payload.occurred_on,
            sync_personal_share=payload.sync_personal_share,
            personal_account_id=payload.personal_account_id,
            personal_category_id=payload.personal_category_id,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return GroupExpenseResponse.model_validate(updated)


@router.delete(
    "/{group_id}/expenses/{expense_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Delete a group expense",
)
def delete_group_expense_endpoint(
    group_id: int,
    expense_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> Response:
    """Delete a Group Expense."""
    try:
        group_service.delete_group_expense(db, group_id, expense_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get(
    "/{group_id}/settlements",
    response_model=GroupSettlementOverviewResponse,
    summary="Get group Net Balances, minimum-transfer Settlement Plan, and Settlement Records",
)
def get_group_settlements_endpoint(
    group_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> GroupSettlementOverviewResponse:
    """Compute Net Balances, minimal transfers, copyable summary, and settled records."""
    try:
        overview = settlement_service.get_group_settlements(db, group_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return GroupSettlementOverviewResponse.model_validate(overview)


@router.post(
    "/{group_id}/settlements",
    response_model=SettlementRecordResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Record a settlement repayment",
)
def create_settlement_record_endpoint(
    group_id: int,
    payload: SettlementRecordCreate,
    db: Annotated[Session, Depends(get_db)],
) -> SettlementRecordResponse:
    """Log a confirmed Settlement Record between two Group Members."""
    try:
        created = settlement_service.create_settlement_record(
            db,
            group_id,
            from_member_id=payload.from_member_id,
            to_member_id=payload.to_member_id,
            amount=payload.amount,
            settled_on=payload.settled_on,
            note=payload.note,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return SettlementRecordResponse.model_validate(created)


@router.delete(
    "/{group_id}/settlements/{settlement_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Delete a settlement record",
)
def delete_settlement_record_endpoint(
    group_id: int,
    settlement_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> Response:
    """Delete a Settlement Record to restore prior balances."""
    try:
        settlement_service.delete_settlement_record(db, group_id, settlement_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
