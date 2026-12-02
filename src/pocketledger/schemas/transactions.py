"""Pydantic schemas for Transaction API requests and responses."""

from datetime import date, datetime
from decimal import Decimal

from pydantic import BaseModel, ConfigDict, field_serializer, field_validator

from pocketledger.db.models import TransactionType
from pocketledger.domain.money import quantize_money


def _parse_decimal_input(value: object) -> Decimal:
    if isinstance(value, float) or isinstance(value, bool):
        raise ValueError(
            "Monetary values must use Decimal, string, or integer; float is forbidden."
        )
    if not isinstance(value, Decimal | str | int):
        raise ValueError("Invalid monetary value type.")
    return quantize_money(value)


class TransactionCreate(BaseModel):
    """Request payload for creating an Expense, Income, or Transfer Transaction."""

    transaction_type: TransactionType
    account_id: int
    to_account_id: int | None = None
    category_id: int | None = None
    amount: Decimal
    occurred_on: date | None = None
    note: str = ""

    @field_validator("amount", mode="before")
    @classmethod
    def validate_amount(cls, value: object) -> Decimal:
        return _parse_decimal_input(value)


class TransactionUpdate(BaseModel):
    """Request payload for updating an existing Transaction."""

    transaction_type: TransactionType | None = None
    account_id: int | None = None
    to_account_id: int | None = None
    category_id: int | None = None
    amount: Decimal | None = None
    occurred_on: date | None = None
    note: str | None = None

    @field_validator("amount", mode="before")
    @classmethod
    def validate_amount(cls, value: object) -> Decimal | None:
        if value is None:
            return None
        return _parse_decimal_input(value)


class TransactionResponse(BaseModel):
    """Response representation of a Transaction."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    transaction_type: TransactionType
    account_id: int
    account_name: str
    to_account_id: int | None
    to_account_name: str | None
    category_id: int | None
    category_name: str | None
    amount: Decimal
    currency: str
    occurred_on: date
    note: str
    source_group_expense_id: int | None = None
    source_group_id: int | None = None
    recurring_rule_id: int | None = None
    receipt_fingerprint: str | None = None
    created_at: datetime
    updated_at: datetime

    @field_serializer("amount")
    def serialize_amount(self, value: Decimal) -> str:
        return str(quantize_money(value))


class QuickParseRequest(BaseModel):
    """Request payload for Quick Entry text preview parsing."""

    text: str


class QuickEntryRequest(BaseModel):
    """Request payload for creating a Transaction from Quick Entry shorthand."""

    text: str
    occurred_on: date | None = None


class QuickParseResponse(BaseModel):
    """Resolved preview payload for Quick Entry shorthand."""

    model_config = ConfigDict(from_attributes=True)

    transaction_type: TransactionType
    amount: Decimal
    currency: str
    note: str
    category_name: str
    category_id: int | None
    category_will_be_created: bool
    account_id: int
    account_name: str

    @field_serializer("amount")
    def serialize_amount(self, value: Decimal) -> str:
        return str(quantize_money(value))
