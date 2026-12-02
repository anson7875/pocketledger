"""Pydantic schemas for local JSON backup export and restore endpoints."""

from pydantic import BaseModel, ConfigDict


class BackupRestoreRequest(BaseModel):
    """Confirmed JSON backup restore request payload."""

    confirm: bool = False
    backup: dict[str, object]


class BackupRestoreResponse(BaseModel):
    """Summary returned after atomically restoring a JSON backup."""

    model_config = ConfigDict(from_attributes=True)

    categories_restored: int
    accounts_restored: int
    transactions_restored: int
    groups_restored: int
    group_expenses_restored: int
    settlements_restored: int
    recurring_rules_restored: int = 0
    merchant_rules_restored: int = 0
    exchange_rates_restored: int = 0
