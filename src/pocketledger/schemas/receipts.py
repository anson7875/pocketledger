"""Pydantic schemas for Receipt Scan and Merchant Category Rule REST API endpoints."""

from datetime import date, datetime
from decimal import Decimal

from pydantic import BaseModel, ConfigDict, field_serializer, field_validator

from pocketledger.domain.fx import quantize_rate
from pocketledger.domain.money import quantize_money


def _parse_decimal_input(value: object) -> Decimal:
    if isinstance(value, float) or isinstance(value, bool):
        raise ValueError(
            "Monetary values must use Decimal, string, or integer; float is forbidden."
        )
    if not isinstance(value, Decimal | str | int):
        raise ValueError("Invalid monetary value type.")
    return quantize_money(value)


class ReceiptLineItemResponse(BaseModel):
    """Serialized Receipt Line Item returned in scan previews."""

    model_config = ConfigDict(from_attributes=True)

    description: str
    amount: Decimal
    quantity: int

    @field_serializer("amount")
    def serialize_amount(self, value: Decimal) -> str:
        return str(quantize_money(value))


class DuplicateMatchResponse(BaseModel):
    """Existing Transaction summary when a scanned receipt shares a fingerprint."""

    model_config = ConfigDict(from_attributes=True)

    transaction_id: int
    occurred_on: date
    amount: Decimal
    currency: str
    note: str
    account_name: str

    @field_serializer("amount")
    def serialize_amount(self, value: Decimal) -> str:
        return str(quantize_money(value))


class ReceiptScanPreviewResponse(BaseModel):
    """Parsed PII-masked preview payload for confirmation."""

    model_config = ConfigDict(from_attributes=True)

    merchant: str | None
    occurred_on: date
    total_amount: Decimal | None
    currency: str
    items: list[ReceiptLineItemResponse]
    reference_no: str | None
    masked_text: str
    fingerprint: str | None
    suggested_note: str
    suggested_account_id: int | None
    suggested_category_id: int | None
    suggested_category_name: str | None
    matched_keyword: str | None
    duplicate_match: DuplicateMatchResponse | None
    base_currency: str = "HKD"
    fx_rate: Decimal | None = None
    converted_base_amount: Decimal | None = None
    total_is_estimated: bool = False

    @field_serializer("total_amount", "converted_base_amount")
    def serialize_monetary_amount(self, value: Decimal | None) -> str | None:
        return str(quantize_money(value)) if value is not None else None

    @field_serializer("fx_rate")
    def serialize_fx_rate(self, value: Decimal | None) -> str | None:
        return str(quantize_rate(value)) if value is not None else None


class ReceiptConfirmRequest(BaseModel):
    """Confirmed receipt payload converted into a personal Expense Transaction."""

    account_id: int
    category_id: int
    amount: Decimal
    occurred_on: date | None = None
    note: str = ""
    receipt_fingerprint: str | None = None
    receipt_currency: str | None = None
    convert_to_account_currency: bool = True

    @field_validator("amount", mode="before")
    @classmethod
    def validate_amount(cls, value: object) -> Decimal:
        return _parse_decimal_input(value)


class MerchantRuleCreate(BaseModel):
    """Payload to create a custom Merchant Category Rule."""

    keyword: str
    category_id: int
    priority: int = 200


class MerchantRuleResponse(BaseModel):
    """Serialized Merchant Category Rule."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    keyword: str
    category_id: int
    category_name: str
    priority: int
    is_system: bool
    created_at: datetime
    updated_at: datetime
