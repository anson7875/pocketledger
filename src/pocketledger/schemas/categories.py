"""Pydantic schemas for Category API requests and responses."""

from datetime import datetime

from pydantic import BaseModel, ConfigDict

from pocketledger.db.models import CategoryType


class CategoryCreate(BaseModel):
    """Request payload for creating a Category."""

    name: str
    category_type: CategoryType


class CategoryUpdate(BaseModel):
    """Request payload for updating a Category."""

    name: str | None = None
    is_archived: bool | None = None


class CategoryResponse(BaseModel):
    """Response representation of a Category."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    category_type: CategoryType
    is_system: bool
    is_archived: bool
    created_at: datetime
    updated_at: datetime
