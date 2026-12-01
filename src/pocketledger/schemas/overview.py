"""Pydantic schemas for Monthly Overview API responses."""

from decimal import Decimal

from pydantic import BaseModel, ConfigDict, field_serializer

from pocketledger.domain.budget import BudgetStatus
from pocketledger.domain.money import quantize_money
from pocketledger.schemas.transactions import TransactionResponse


class MonthlyBudgetSummaryResponse(BaseModel):
    """Serialized Monthly Budget utilization metrics."""

    model_config = ConfigDict(from_attributes=True)

    budget_amount: Decimal
    spent_amount: Decimal
    remaining_amount: Decimal
    usage_percentage: Decimal
    bar_width_percentage: Decimal
    status: BudgetStatus

    @field_serializer("budget_amount", "spent_amount", "remaining_amount")
    def serialize_money(self, value: Decimal) -> str:
        return str(quantize_money(value))

    @field_serializer("usage_percentage", "bar_width_percentage")
    def serialize_percentage(self, value: Decimal) -> str:
        return f"{value:.1f}"


class CategoryBreakdownResponse(BaseModel):
    """Aggregated Category spending item in Monthly Overview."""

    model_config = ConfigDict(from_attributes=True)

    category_id: int
    category_name: str
    total: Decimal
    percentage: Decimal
    color: str

    @field_serializer("total")
    def serialize_total(self, value: Decimal) -> str:
        return str(quantize_money(value))

    @field_serializer("percentage")
    def serialize_percentage(self, value: Decimal) -> str:
        return f"{value:.1f}"


class MonthlyOverviewResponse(BaseModel):
    """Monthly Overview response payload."""

    model_config = ConfigDict(from_attributes=True)

    month: str
    currency: str
    total_account_balance: Decimal
    total_income: Decimal
    total_expenses: Decimal
    net_cash_flow: Decimal
    budget: MonthlyBudgetSummaryResponse | None = None
    category_breakdown: list[CategoryBreakdownResponse]
    recent_transactions: list[TransactionResponse]

    @field_serializer("total_account_balance", "total_income", "total_expenses", "net_cash_flow")
    def serialize_money(self, value: Decimal) -> str:
        return str(quantize_money(value))
