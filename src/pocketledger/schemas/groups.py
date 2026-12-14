"""Pydantic schemas for Split Group, Group Member, and Group Expense APIs."""

from datetime import date, datetime
from decimal import Decimal

from pydantic import BaseModel, ConfigDict, Field, field_serializer, field_validator

from pocketledger.db.models import RoundingMode, SplitMode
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


def _parse_rate_input(value: object) -> Decimal:
    if isinstance(value, float) or isinstance(value, bool):
        raise ValueError("Exchange rates must use Decimal, string, or integer; float is forbidden.")
    if not isinstance(value, Decimal | str | int):
        raise ValueError("Invalid exchange rate type.")
    return quantize_rate(value)


class SplitGroupCreate(BaseModel):
    """Request payload for creating a Split Group."""

    name: str
    member_names: list[str] = Field(default_factory=list)
    self_name: str = "我"
    currency: str | None = None


class SplitGroupUpdate(BaseModel):
    """Request payload for renaming a Split Group."""

    name: str


class GroupMemberCreate(BaseModel):
    """Request payload for adding a Group Member."""

    name: str


class GroupMemberUpdate(BaseModel):
    """Request payload for renaming a Group Member."""

    name: str


class ExpenseSplitInput(BaseModel):
    """Participant split specification for creating or updating a Group Expense."""

    member_id: int
    exact_amount: Decimal | None = None
    shares: Decimal | None = None

    @field_validator("exact_amount", "shares", mode="before")
    @classmethod
    def validate_decimal_fields(cls, value: object) -> Decimal | None:
        if value is None:
            return None
        return _parse_decimal_input(value)


class GroupExpenseCreate(BaseModel):
    """Request payload for creating a Group Expense."""

    payer_member_id: int
    description: str
    total_amount: Decimal
    currency: str | None = Field(default=None, min_length=3, max_length=3)
    fx_rate: Decimal | None = Field(default=None, gt=0)
    group_amount: Decimal | None = Field(default=None, gt=0)
    split_mode: SplitMode = SplitMode.EQUAL
    rounding_mode: RoundingMode = RoundingMode.INTEGER
    occurred_on: date | None = None
    splits: list[ExpenseSplitInput]
    sync_personal_share: bool = False
    personal_account_id: int | None = None
    personal_category_id: int | None = None

    @field_validator("total_amount", "group_amount", mode="before")
    @classmethod
    def validate_total_amount(cls, value: object) -> Decimal | None:
        if value is None:
            return None
        return _parse_decimal_input(value)

    @field_validator("fx_rate", mode="before")
    @classmethod
    def validate_fx_rate(cls, value: object) -> Decimal | None:
        if value is None:
            return None
        return _parse_rate_input(value)


class GroupExpenseUpdate(BaseModel):
    """Request payload for updating a Group Expense."""

    payer_member_id: int | None = None
    description: str | None = None
    total_amount: Decimal | None = None
    currency: str | None = Field(default=None, min_length=3, max_length=3)
    fx_rate: Decimal | None = Field(default=None, gt=0)
    group_amount: Decimal | None = Field(default=None, gt=0)
    split_mode: SplitMode | None = None
    rounding_mode: RoundingMode | None = None
    occurred_on: date | None = None
    splits: list[ExpenseSplitInput] | None = None
    sync_personal_share: bool | None = None
    personal_account_id: int | None = None
    personal_category_id: int | None = None

    @field_validator("total_amount", "group_amount", mode="before")
    @classmethod
    def validate_total_amount(cls, value: object) -> Decimal | None:
        if value is None:
            return None
        return _parse_decimal_input(value)

    @field_validator("fx_rate", mode="before")
    @classmethod
    def validate_fx_rate(cls, value: object) -> Decimal | None:
        if value is None:
            return None
        return _parse_rate_input(value)


class GroupMemberResponse(BaseModel):
    """Response representation of a Group Member."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    group_id: int
    name: str
    is_self: bool
    created_at: datetime
    updated_at: datetime


class ExpenseSplitResponse(BaseModel):
    """Response representation of an Expense Split."""

    model_config = ConfigDict(from_attributes=True)

    member_id: int
    member_name: str
    is_self: bool
    share_amount: Decimal
    share_weight: Decimal | None
    original_share_amount: Decimal | None = None

    @field_serializer("share_amount")
    def serialize_share_amount(self, value: Decimal) -> str:
        return str(quantize_money(value))

    @field_serializer("share_weight", "original_share_amount")
    def serialize_optional_money(self, value: Decimal | None) -> str | None:
        return str(quantize_money(value)) if value is not None else None


class GroupExpenseResponse(BaseModel):
    """Response representation of a Group Expense with computed splits."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    group_id: int
    payer_member_id: int
    payer_name: str
    description: str
    total_amount: Decimal
    currency: str
    fx_rate: Decimal
    group_amount: Decimal
    group_currency: str
    split_mode: SplitMode
    rounding_mode: RoundingMode
    occurred_on: date
    splits: list[ExpenseSplitResponse]
    synced_transaction_id: int | None = None
    synced_account_id: int | None = None
    synced_category_id: int | None = None
    created_at: datetime
    updated_at: datetime

    @field_serializer("total_amount", "group_amount")
    def serialize_money_fields(self, value: Decimal) -> str:
        return str(quantize_money(value))

    @field_serializer("fx_rate")
    def serialize_fx_rate(self, value: Decimal) -> str:
        return str(quantize_rate(value))


class SplitGroupSummaryResponse(BaseModel):
    """Summary response for listing Split Groups."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    currency: str
    member_count: int
    expense_count: int
    total_spent: Decimal
    created_at: datetime
    updated_at: datetime

    @field_serializer("total_spent")
    def serialize_total_spent(self, value: Decimal) -> str:
        return str(quantize_money(value))


class SettlementRecordCreate(BaseModel):
    """Request payload for logging a Settlement Record."""

    from_member_id: int
    to_member_id: int
    amount: Decimal
    settled_on: date | None = None
    note: str = ""

    @field_validator("amount", mode="before")
    @classmethod
    def validate_amount(cls, value: object) -> Decimal:
        return _parse_decimal_input(value)


class MemberBalanceResponse(BaseModel):
    """Response representation of a member's Net Balance."""

    model_config = ConfigDict(from_attributes=True)

    member_id: int
    member_name: str
    is_self: bool
    net_balance: Decimal

    @field_serializer("net_balance")
    def serialize_net_balance(self, value: Decimal) -> str:
        return str(quantize_money(value))


class SuggestedTransferResponse(BaseModel):
    """Response representation of a suggested settlement transfer."""

    model_config = ConfigDict(from_attributes=True)

    from_member_id: int
    from_member_name: str
    to_member_id: int
    to_member_name: str
    amount: Decimal

    @field_serializer("amount")
    def serialize_amount(self, value: Decimal) -> str:
        return str(quantize_money(value))


class SettlementRecordResponse(BaseModel):
    """Response representation of a persisted Settlement Record."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    group_id: int
    from_member_id: int
    from_member_name: str
    to_member_id: int
    to_member_name: str
    amount: Decimal
    currency: str
    settled_on: date
    note: str
    created_at: datetime

    @field_serializer("amount")
    def serialize_amount(self, value: Decimal) -> str:
        return str(quantize_money(value))


class GroupSettlementOverviewResponse(BaseModel):
    """Complete settlement overview for a Split Group."""

    model_config = ConfigDict(from_attributes=True)

    group_id: int
    group_name: str
    currency: str
    total_spent: Decimal
    balances: list[MemberBalanceResponse]
    suggested_transfers: list[SuggestedTransferResponse]
    records: list[SettlementRecordResponse]
    summary_text: str

    @field_serializer("total_spent")
    def serialize_total_spent(self, value: Decimal) -> str:
        return str(quantize_money(value))


class SplitGroupDetailResponse(BaseModel):
    """Full Split Group detail response with members and Group Expenses."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    currency: str
    members: list[GroupMemberResponse]
    expenses: list[GroupExpenseResponse]
    total_spent: Decimal
    created_at: datetime
    updated_at: datetime

    @field_serializer("total_spent")
    def serialize_total_spent(self, value: Decimal) -> str:
        return str(quantize_money(value))
