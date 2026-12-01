"""Pydantic schemas for Recurring Income and Expense rule API requests and responses."""

from datetime import date, datetime
from decimal import Decimal

from pydantic import BaseModel, ConfigDict, field_serializer, field_validator

from pocketledger.db.models import RecurringFrequency, TransactionType
from pocketledger.domain.money import quantize_money


def _parse_decimal_input(value: object) -> Decimal:
    if isinstance(value, float) or isinstance(value, bool):
        raise ValueError(
            "Monetary values must use Decimal, string, or integer; float is forbidden."
        )
    if not isinstance(value, Decimal | str | int):
        raise ValueError("Invalid monetary value type.")
    return quantize_money(value)


class RecurringRuleCreate(BaseModel):
    """Request payload for creating a Recurring Income or Expense rule."""

    name: str
    transaction_type: TransactionType
    account_id: int
    category_id: int
    amount: Decimal
    frequency: RecurringFrequency
    day_of_month: int | None = None
    weekday: int | None = None
    nth_weekday: int | None = None
    start_on: date | None = None
    is_active: bool = True

    @field_validator("amount", mode="before")
    @classmethod
    def validate_amount(cls, value: object) -> Decimal:
        return _parse_decimal_input(value)


class RecurringRuleUpdate(BaseModel):
    """Request payload for updating an existing Recurring Rule."""

    name: str | None = None
    transaction_type: TransactionType | None = None
    account_id: int | None = None
    category_id: int | None = None
    amount: Decimal | None = None
    frequency: RecurringFrequency | None = None
    day_of_month: int | None = None
    weekday: int | None = None
    nth_weekday: int | None = None
    start_on: date | None = None
    is_active: bool | None = None

    @field_validator("amount", mode="before")
    @classmethod
    def validate_amount(cls, value: object) -> Decimal | None:
        if value is None:
            return None
        return _parse_decimal_input(value)


class RecurringRuleResponse(BaseModel):
    """Response representation of a Recurring Rule."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    transaction_type: TransactionType
    account_id: int
    account_name: str
    category_id: int
    category_name: str
    amount: Decimal
    currency: str
    frequency: RecurringFrequency
    day_of_month: int | None
    weekday: int | None
    nth_weekday: int | None
    schedule_label: str
    start_on: date
    next_run_on: date
    is_active: bool
    created_at: datetime
    updated_at: datetime

    @field_serializer("amount")
    def serialize_amount(self, value: Decimal) -> str:
        return str(quantize_money(value))


class RecurringRunResponse(BaseModel):
    """Response payload returned after processing due recurring rules."""

    transactions_created: int
