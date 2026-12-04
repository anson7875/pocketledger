"""Pydantic schemas for Exchange Rate REST API endpoints."""

from datetime import date, datetime
from decimal import Decimal

from pydantic import BaseModel, ConfigDict, field_serializer, field_validator

from pocketledger.domain.fx import normalize_currency, quantize_rate
from pocketledger.domain.money import quantize_money


def _parse_rate_input(value: object) -> Decimal:
    if isinstance(value, float) or isinstance(value, bool):
        raise ValueError("Exchange rates must use Decimal, string, or integer; float is forbidden.")
    if not isinstance(value, Decimal | str | int):
        raise ValueError("Invalid exchange rate type.")
    return quantize_rate(value)


class ExchangeRateUpsert(BaseModel):
    """Payload to manually create or update a dated exchange rate snapshot."""

    from_currency: str
    to_currency: str
    rate: Decimal
    as_of_date: date | None = None

    @field_validator("from_currency", "to_currency")
    @classmethod
    def validate_currency(cls, value: str) -> str:
        return normalize_currency(value)

    @field_validator("rate", mode="before")
    @classmethod
    def validate_rate(cls, value: object) -> Decimal:
        return _parse_rate_input(value)


class ExchangeRateResponse(BaseModel):
    """Serialized Exchange Rate snapshot with 6-decimal precision string rate."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    from_currency: str
    to_currency: str
    rate: Decimal
    as_of_date: date
    source: str
    updated_at: datetime

    @field_serializer("rate")
    def serialize_rate(self, value: Decimal) -> str:
        return str(quantize_rate(value))


class ExchangeConvertResponse(BaseModel):
    """Serialized currency conversion preview."""

    amount: Decimal
    from_currency: str
    to_currency: str
    rate: Decimal
    converted_amount: Decimal
    as_of_date: date

    @field_serializer("amount", "converted_amount")
    def serialize_money(self, value: Decimal) -> str:
        return str(quantize_money(value))

    @field_serializer("rate")
    def serialize_rate(self, value: Decimal) -> str:
        return str(quantize_rate(value))


class FxAutoRefreshResponse(BaseModel):
    """Serialized result for silent or page-refresh FX rate auto-refresh."""

    refreshed: bool
    changed: bool
    status: str
    rate_count: int
    latest_as_of_date: date | None
    latest_source: str | None
    message: str
