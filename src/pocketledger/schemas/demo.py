"""Pydantic schemas for Demo dataset reset endpoints."""

from pydantic import BaseModel, ConfigDict


class DemoResetRequest(BaseModel):
    """Explicit confirmation payload required to reset local data with Demo records."""

    confirm: bool = False


class DemoResetResponse(BaseModel):
    """Summary returned after loading or resetting synthetic Demo data."""

    model_config = ConfigDict(from_attributes=True)

    accounts_created: int
    transactions_created: int
    groups_created: int
    group_expenses_created: int
    settlements_created: int
    currency: str
    month: str
