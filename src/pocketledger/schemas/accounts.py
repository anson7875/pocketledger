"""Pydantic schemas for Account API requests and responses."""

from datetime import datetime
from decimal import Decimal

from pydantic import BaseModel, ConfigDict, field_serializer, field_validator

from pocketledger.db.models import AccountType
from pocketledger.domain.money import ZERO, quantize_money


def _parse_decimal_input(value: object) -> Decimal:
    if isinstance(value, float) or isinstance(value, bool):
        raise ValueError(
            "Monetary values must use Decimal, string, or integer; float is forbidden."
        )
    if not isinstance(value, Decimal | str | int):
        raise ValueError("Invalid monetary value type.")
    return quantize_money(value)


class AccountCreate(BaseModel):
    """Request payload for creating an Account."""

    name: str
    account_type: AccountType
    initial_balance: Decimal = ZERO
    currency: str | None = None
    is_default: bool = False

    @field_validator("initial_balance", mode="before")
    @classmethod
    def validate_initial_balance(cls, value: object) -> Decimal:
        return _parse_decimal_input(value)


class AccountUpdate(BaseModel):
    """Request payload for updating an Account."""

    name: str | None = None
    account_type: AccountType | None = None
    initial_balance: Decimal | None = None
    is_default: bool | None = None
    is_archived: bool | None = None

    @field_validator("initial_balance", mode="before")
    @classmethod
    def validate_initial_balance(cls, value: object) -> Decimal | None:
        if value is None:
            return None
        return _parse_decimal_input(value)


class AccountResponse(BaseModel):
    """Response representation of an Account with live computed balance."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    account_type: AccountType
    currency: str
    initial_balance: Decimal
    balance: Decimal
    is_default: bool
    is_archived: bool
    created_at: datetime
    updated_at: datetime

    @field_serializer("initial_balance", "balance")
    def serialize_decimal(self, value: Decimal) -> str:
        return str(quantize_money(value))
