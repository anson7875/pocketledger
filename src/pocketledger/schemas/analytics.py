"""Pydantic schemas for Net Worth, multi-month comparisons, and Annual Summary."""

from decimal import Decimal

from pydantic import BaseModel, ConfigDict, field_serializer

from pocketledger.domain.money import quantize_money
from pocketledger.schemas.overview import CategoryBreakdownResponse


class CurrencyHoldingResponse(BaseModel):
    """Active Account balance holdings aggregated by native currency."""

    model_config = ConfigDict(from_attributes=True)

    currency: str
    native_balance: Decimal
    base_balance: Decimal
    assets_base: Decimal
    liabilities_base: Decimal
    account_count: int

    @field_serializer("native_balance", "base_balance", "assets_base", "liabilities_base")
    def serialize_money(self, value: Decimal) -> str:
        return str(quantize_money(value))


class NetWorthPointResponse(BaseModel):
    """Single month-end Net Worth snapshot."""

    model_config = ConfigDict(from_attributes=True)

    month: str
    label: str
    assets: Decimal
    liabilities: Decimal
    net_worth: Decimal
    svg_x: Decimal
    svg_y: Decimal

    @field_serializer("assets", "liabilities", "net_worth")
    def serialize_money(self, value: Decimal) -> str:
        return str(quantize_money(value))

    @field_serializer("svg_x", "svg_y")
    def serialize_coord(self, value: Decimal) -> str:
        return f"{value:.1f}"


class NetWorthTrendResponse(BaseModel):
    """Multi-month Net Worth trend and currency breakdown."""

    model_config = ConfigDict(from_attributes=True)

    currency: str
    months: int
    current_net_worth: Decimal
    current_assets: Decimal
    current_liabilities: Decimal
    change_amount: Decimal
    change_percentage: Decimal | None
    min_value: Decimal
    max_value: Decimal
    points: list[NetWorthPointResponse]
    polyline_points: str
    area_points: str
    currency_breakdown: list[CurrencyHoldingResponse]

    @field_serializer(
        "current_net_worth",
        "current_assets",
        "current_liabilities",
        "change_amount",
        "min_value",
        "max_value",
    )
    def serialize_money(self, value: Decimal) -> str:
        return str(quantize_money(value))

    @field_serializer("change_percentage")
    def serialize_percentage(self, value: Decimal | None) -> str | None:
        return f"{value:.1f}" if value is not None else None


class MonthlyComparisonPointResponse(BaseModel):
    """Single calendar-month Income vs Expense comparison entry."""

    model_config = ConfigDict(from_attributes=True)

    month: str
    label: str
    income: Decimal
    expenses: Decimal
    net_cash_flow: Decimal
    income_bar_height: Decimal
    expense_bar_height: Decimal

    @field_serializer("income", "expenses", "net_cash_flow")
    def serialize_money(self, value: Decimal) -> str:
        return str(quantize_money(value))

    @field_serializer("income_bar_height", "expense_bar_height")
    def serialize_bar_height(self, value: Decimal) -> str:
        return f"{value:.1f}"


class MonthlyComparisonResponse(BaseModel):
    """Multi-month Income vs Expense summary."""

    model_config = ConfigDict(from_attributes=True)

    currency: str
    months: int
    points: list[MonthlyComparisonPointResponse]
    total_income: Decimal
    total_expenses: Decimal
    net_cash_flow: Decimal
    average_monthly_expense: Decimal
    max_monthly_amount: Decimal

    @field_serializer(
        "total_income",
        "total_expenses",
        "net_cash_flow",
        "average_monthly_expense",
        "max_monthly_amount",
    )
    def serialize_money(self, value: Decimal) -> str:
        return str(quantize_money(value))


class AnalyticsOverviewResponse(BaseModel):
    """Combined multi-month Net Worth trend and cash-flow comparison payload."""

    model_config = ConfigDict(from_attributes=True)

    currency: str
    months: int
    net_worth: NetWorthTrendResponse
    monthly_comparison: MonthlyComparisonResponse


class AnnualSummaryResponse(BaseModel):
    """Full calendar-year Income, Expense, Savings Rate, and Category Breakdown."""

    model_config = ConfigDict(from_attributes=True)

    year: int
    currency: str
    total_income: Decimal
    total_expenses: Decimal
    net_savings: Decimal
    savings_rate: Decimal | None
    monthly_points: list[MonthlyComparisonPointResponse]
    category_breakdown: list[CategoryBreakdownResponse]

    @field_serializer("total_income", "total_expenses", "net_savings")
    def serialize_money(self, value: Decimal) -> str:
        return str(quantize_money(value))

    @field_serializer("savings_rate")
    def serialize_savings_rate(self, value: Decimal | None) -> str | None:
        return f"{value:.1f}" if value is not None else None
