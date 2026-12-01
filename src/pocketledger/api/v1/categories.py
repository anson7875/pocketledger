"""Categories JSON REST API endpoints."""

from typing import Annotated, NoReturn

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from sqlalchemy.orm import Session

from pocketledger.db.models import CategoryType
from pocketledger.db.session import get_db
from pocketledger.domain.errors import (
    ConflictError,
    DomainError,
    NotFoundError,
    ResourceInUseError,
    ValidationError,
)
from pocketledger.schemas.categories import CategoryCreate, CategoryResponse, CategoryUpdate
from pocketledger.services import categories as category_service

router = APIRouter(prefix="/categories", tags=["categories"])


def _raise_http_error(exc: DomainError) -> NoReturn:
    if isinstance(exc, NotFoundError):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from exc
    if isinstance(exc, (ResourceInUseError, ConflictError)):
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=str(exc)) from exc
    if isinstance(exc, ValidationError):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc
    raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc


@router.get("", response_model=list[CategoryResponse], summary="List categories")
def list_categories_endpoint(
    db: Annotated[Session, Depends(get_db)],
    category_type: Annotated[CategoryType | None, Query()] = None,
    include_archived: Annotated[bool, Query()] = False,
) -> list[CategoryResponse]:
    """List Expense and/or Income Categories."""
    items = category_service.list_categories(
        db, category_type=category_type, include_archived=include_archived
    )
    return [CategoryResponse.model_validate(item) for item in items]


@router.post(
    "",
    response_model=CategoryResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create a category",
)
def create_category_endpoint(
    payload: CategoryCreate,
    db: Annotated[Session, Depends(get_db)],
) -> CategoryResponse:
    """Create a custom Expense or Income Category."""
    try:
        created = category_service.create_category(
            db, name=payload.name, category_type=payload.category_type
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return CategoryResponse.model_validate(created)


@router.get("/{category_id}", response_model=CategoryResponse, summary="Get a single category")
def get_category_endpoint(
    category_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> CategoryResponse:
    """Fetch a single Category by ID."""
    try:
        item = category_service.get_category(db, category_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return CategoryResponse.model_validate(item)


@router.patch("/{category_id}", response_model=CategoryResponse, summary="Update a category")
def update_category_endpoint(
    category_id: int,
    payload: CategoryUpdate,
    db: Annotated[Session, Depends(get_db)],
) -> CategoryResponse:
    """Rename or archive/unarchive a Category."""
    try:
        updated = category_service.update_category(
            db,
            category_id,
            name=payload.name,
            is_archived=payload.is_archived,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return CategoryResponse.model_validate(updated)


@router.post(
    "/{category_id}/archive", response_model=CategoryResponse, summary="Archive a category"
)
def archive_category_endpoint(
    category_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> CategoryResponse:
    """Archive a Category while preserving historical transactions."""
    try:
        updated = category_service.archive_category(db, category_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return CategoryResponse.model_validate(updated)


@router.post(
    "/{category_id}/unarchive", response_model=CategoryResponse, summary="Unarchive a category"
)
def unarchive_category_endpoint(
    category_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> CategoryResponse:
    """Restore an archived Category to active status."""
    try:
        updated = category_service.unarchive_category(db, category_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return CategoryResponse.model_validate(updated)


@router.delete(
    "/{category_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Delete an unused category",
)
def delete_category_endpoint(
    category_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> Response:
    """Hard-delete a Category if unused; return 409 Conflict if referenced by Transactions."""
    try:
        category_service.delete_category(db, category_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
