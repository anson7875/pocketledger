"""Pydantic schemas for Monthly Budget configuration API."""

from decimal import Decimal

from pydantic import BaseModel, ConfigDict, field_serializer, field_validator

from pocketledger.domain.money import quantize_money


def _parse_optional_decimal_input(value: object) -> Decimal | None:
    if value is None:
        return None
    if isinstance(value, float) or isinstance(value, bool):
        raise ValueError(
            "Monetary values must use Decimal, string, or integer; float is forbidden."
        )
    if not isinstance(value, Decimal | str | int):
        raise ValueError("Invalid monetary value type.")
    return quantize_money(value)


class BudgetUpdate(BaseModel):
    """Payload to set or clear the owner's Monthly Budget."""

    amount: Decimal | None = None

    @field_validator("amount", mode="before")
    @classmethod
    def validate_amount(cls, value: object) -> Decimal | None:
        return _parse_optional_decimal_input(value)


class BudgetResponse(BaseModel):
    """Current Monthly Budget setting response."""

    model_config = ConfigDict(from_attributes=True)

    amount: Decimal | None
    currency: str

    @field_serializer("amount")
    def serialize_amount(self, value: Decimal | None) -> str | None:
        return str(quantize_money(value)) if value is not None else None
