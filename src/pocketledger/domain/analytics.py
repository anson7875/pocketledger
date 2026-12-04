"""Pure domain models, SVG geometry, and CSV export helpers for local analytics."""

import csv
import io
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import date
from decimal import ROUND_HALF_UP, Decimal

from pocketledger.domain.errors import ValidationError
from pocketledger.domain.money import ZERO, quantize_money
from pocketledger.domain.overview import CategoryBreakdownItem, compute_category_breakdown

ALLOWED_ANALYTICS_MONTHS: tuple[int, ...] = (6, 12)
PERCENT_SCALE = Decimal("0.1")
HUNDRED = Decimal("100")
SVG_X_LEFT = Decimal("16")
SVG_X_RIGHT = Decimal("304")
SVG_Y_TOP = Decimal("14")
SVG_Y_BOTTOM = Decimal("116")
SVG_Y_MID = Decimal("65.0")
MIN_VISIBLE_BAR_PCT = Decimal("4.0")


@dataclass(frozen=True, slots=True)
class CurrencyHolding:
    """Active Account balance holdings aggregated by native currency."""

    currency: str
    native_balance: Decimal
    base_balance: Decimal
    assets_base: Decimal
    liabilities_base: Decimal
    account_count: int


@dataclass(frozen=True, slots=True)
class NetWorthPoint:
    """Single calendar-month Net Worth snapshot with SVG chart coordinates."""

    month: str
    label: str
    assets: Decimal
    liabilities: Decimal
    net_worth: Decimal
    svg_x: Decimal
    svg_y: Decimal


@dataclass(frozen=True, slots=True)
class NetWorthTrend:
    """Historical Net Worth series and currency breakdown in Base Currency."""

    currency: str
    months: int
    current_net_worth: Decimal
    current_assets: Decimal
    current_liabilities: Decimal
    change_amount: Decimal
    change_percentage: Decimal | None
    min_value: Decimal
    max_value: Decimal
    points: list[NetWorthPoint]
    polyline_points: str
    area_points: str
    currency_breakdown: list[CurrencyHolding]


@dataclass(frozen=True, slots=True)
class MonthlyComparisonPoint:
    """Single calendar-month Income vs Expense comparison entry."""

    month: str
    label: str
    income: Decimal
    expenses: Decimal
    net_cash_flow: Decimal
    income_bar_height: Decimal
    expense_bar_height: Decimal


@dataclass(frozen=True, slots=True)
class MonthlyComparisonSummary:
    """Multi-month Income vs Expense comparison summary in Base Currency."""

    currency: str
    months: int
    points: list[MonthlyComparisonPoint]
    total_income: Decimal
    total_expenses: Decimal
    net_cash_flow: Decimal
    average_monthly_expense: Decimal
    max_monthly_amount: Decimal


@dataclass(frozen=True, slots=True)
class AnalyticsOverview:
    """Combined multi-month Net Worth trend and cash-flow comparison."""

    currency: str
    months: int
    net_worth: NetWorthTrend
    monthly_comparison: MonthlyComparisonSummary


@dataclass(frozen=True, slots=True)
class AnnualSummary:
    """Full calendar-year Income, Expense, Savings Rate, and Category Breakdown."""

    year: int
    currency: str
    total_income: Decimal
    total_expenses: Decimal
    net_savings: Decimal
    savings_rate: Decimal | None
    monthly_points: list[MonthlyComparisonPoint]
    category_breakdown: list[CategoryBreakdownItem]


def parse_months_range(months: int | None) -> int:
    """Validate requested multi-month window (6 or 12 months)."""
    resolved = 6 if months is None else months
    if resolved not in ALLOWED_ANALYTICS_MONTHS:
        raise ValidationError("分析區間僅支援 6 或 12 個月。")
    return resolved


def parse_year_param(year: int | None, today: date | None = None) -> int:
    """Resolve and validate a calendar year (1900-2100)."""
    resolved = (today or date.today()).year if year is None else year
    if not (1900 <= resolved <= 2100):
        raise ValidationError("年份超出有效範圍（1900 至 2100）。")
    return resolved


def recent_month_keys(months: int, today: date | None = None) -> list[tuple[int, int]]:
    """Return chronological (year, month) pairs ending at today's month."""
    ref = today or date.today()
    anchor = ref.year * 12 + (ref.month - 1)
    result: list[tuple[int, int]] = []
    for offset in range(months - 1, -1, -1):
        y, zero_m = divmod(anchor - offset, 12)
        result.append((y, zero_m + 1))
    return result


def _short_month_label(month_key: str) -> str:
    month_num = int(month_key.split("-")[1])
    return f"{month_num}月"


def _quantize_coord(value: Decimal) -> Decimal:
    return value.quantize(PERCENT_SCALE, rounding=ROUND_HALF_UP)


def build_net_worth_trend(
    currency: str,
    months: int,
    raw_points: Sequence[tuple[str, Decimal, Decimal]],
    currency_breakdown: Sequence[CurrencyHolding],
) -> NetWorthTrend:
    """Build historical Net Worth series and pure-Decimal SVG polyline/area coordinates."""
    if not raw_points:
        return NetWorthTrend(
            currency=currency,
            months=months,
            current_net_worth=ZERO,
            current_assets=ZERO,
            current_liabilities=ZERO,
            change_amount=ZERO,
            change_percentage=None,
            min_value=ZERO,
            max_value=ZERO,
            points=[],
            polyline_points="",
            area_points="",
            currency_breakdown=list(currency_breakdown),
        )

    normalized: list[tuple[str, Decimal, Decimal, Decimal]] = []
    for month_key, raw_assets, raw_liabilities in raw_points:
        assets = quantize_money(raw_assets)
        liabilities = quantize_money(raw_liabilities)
        net_worth = quantize_money(assets - liabilities)
        normalized.append((month_key, assets, liabilities, net_worth))

    net_values = [item[3] for item in normalized]
    min_value = min(net_values)
    max_value = max(net_values)
    span = max_value - min_value

    count = len(normalized)
    x_span = SVG_X_RIGHT - SVG_X_LEFT
    y_span = SVG_Y_BOTTOM - SVG_Y_TOP

    points: list[NetWorthPoint] = []
    for idx, (month_key, assets, liabilities, net_worth) in enumerate(normalized):
        if count == 1:
            svg_x = _quantize_coord((SVG_X_LEFT + SVG_X_RIGHT) / Decimal("2"))
        else:
            svg_x = _quantize_coord(SVG_X_LEFT + (x_span * Decimal(idx)) / Decimal(count - 1))

        if span == ZERO:
            svg_y = SVG_Y_MID
        else:
            svg_y = _quantize_coord(SVG_Y_BOTTOM - ((net_worth - min_value) * y_span) / span)

        points.append(
            NetWorthPoint(
                month=month_key,
                label=_short_month_label(month_key),
                assets=assets,
                liabilities=liabilities,
                net_worth=net_worth,
                svg_x=svg_x,
                svg_y=svg_y,
            )
        )

    polyline_coords = [f"{pt.svg_x},{pt.svg_y}" for pt in points]
    polyline_points = " ".join(polyline_coords)
    baseline = f"{SVG_Y_BOTTOM:.1f}"
    area_points = f"{points[0].svg_x},{baseline} {polyline_points} {points[-1].svg_x},{baseline}"

    first_point = points[0]
    last_point = points[-1]
    change_amount = quantize_money(last_point.net_worth - first_point.net_worth)
    if first_point.net_worth != ZERO:
        change_percentage: Decimal | None = (
            (change_amount * HUNDRED) / abs(first_point.net_worth)
        ).quantize(PERCENT_SCALE, rounding=ROUND_HALF_UP)
    else:
        change_percentage = None

    return NetWorthTrend(
        currency=currency,
        months=months,
        current_net_worth=last_point.net_worth,
        current_assets=last_point.assets,
        current_liabilities=last_point.liabilities,
        change_amount=change_amount,
        change_percentage=change_percentage,
        min_value=min_value,
        max_value=max_value,
        points=points,
        polyline_points=polyline_points,
        area_points=area_points,
        currency_breakdown=list(currency_breakdown),
    )


def _bar_height_pct(amount: Decimal, max_amount: Decimal) -> Decimal:
    if amount <= ZERO or max_amount <= ZERO:
        return Decimal("0.0")
    pct = _quantize_coord((amount * HUNDRED) / max_amount)
    return max(MIN_VISIBLE_BAR_PCT, pct)


def build_monthly_comparison(
    currency: str,
    months: int,
    raw_points: Sequence[tuple[str, Decimal, Decimal]],
) -> MonthlyComparisonSummary:
    """Build multi-month Income vs Expense comparison with Decimal bar heights."""
    normalized = [
        (month_key, quantize_money(income), quantize_money(expenses))
        for month_key, income, expenses in raw_points
    ]
    max_monthly_amount = max(
        [ZERO, *(max(inc, exp) for _, inc, exp in normalized)],
    )

    points: list[MonthlyComparisonPoint] = []
    total_income = ZERO
    total_expenses = ZERO

    for month_key, income, expenses in normalized:
        total_income += income
        total_expenses += expenses
        points.append(
            MonthlyComparisonPoint(
                month=month_key,
                label=_short_month_label(month_key),
                income=income,
                expenses=expenses,
                net_cash_flow=quantize_money(income - expenses),
                income_bar_height=_bar_height_pct(income, max_monthly_amount),
                expense_bar_height=_bar_height_pct(expenses, max_monthly_amount),
            )
        )

    total_income = quantize_money(total_income)
    total_expenses = quantize_money(total_expenses)
    net_cash_flow = quantize_money(total_income - total_expenses)
    avg_expense = quantize_money(total_expenses / Decimal(len(points))) if points else ZERO

    return MonthlyComparisonSummary(
        currency=currency,
        months=months,
        points=points,
        total_income=total_income,
        total_expenses=total_expenses,
        net_cash_flow=net_cash_flow,
        average_monthly_expense=avg_expense,
        max_monthly_amount=quantize_money(max_monthly_amount),
    )


def build_annual_summary(
    year: int,
    currency: str,
    monthly_raw: Sequence[tuple[str, Decimal, Decimal]],
    category_expenses: Sequence[tuple[int, str, Decimal]],
) -> AnnualSummary:
    """Build full calendar-year summary, savings rate, and Category spending breakdown."""
    comparison = build_monthly_comparison(currency, 12, monthly_raw)
    net_savings = quantize_money(comparison.total_income - comparison.total_expenses)
    if comparison.total_income > ZERO:
        savings_rate: Decimal | None = ((net_savings * HUNDRED) / comparison.total_income).quantize(
            PERCENT_SCALE, rounding=ROUND_HALF_UP
        )
    else:
        savings_rate = None

    breakdown = compute_category_breakdown(category_expenses, comparison.total_expenses)
    return AnnualSummary(
        year=year,
        currency=currency,
        total_income=comparison.total_income,
        total_expenses=comparison.total_expenses,
        net_savings=net_savings,
        savings_rate=savings_rate,
        monthly_points=comparison.points,
        category_breakdown=breakdown,
    )


def render_annual_summary_csv(summary: AnnualSummary) -> str:
    """Render an AnnualSummary to UTF-8 BOM CSV with Traditional Chinese headers."""
    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\r\n")

    savings_rate_str = f"{summary.savings_rate:.1f}" if summary.savings_rate is not None else "--"
    writer.writerow(["PocketLedger 年度財務摘要"])
    writer.writerow(["年份", str(summary.year)])
    writer.writerow(["基準貨幣", summary.currency])
    writer.writerow(["全年總收入", str(quantize_money(summary.total_income))])
    writer.writerow(["全年總支出", str(quantize_money(summary.total_expenses))])
    writer.writerow(["全年淨儲蓄", str(quantize_money(summary.net_savings))])
    writer.writerow(["儲蓄率(%)", savings_rate_str])

    writer.writerow([])
    writer.writerow(["月度收支明細"])
    writer.writerow(["月份", "收入", "支出", "淨結餘"])
    for pt in summary.monthly_points:
        writer.writerow(
            [
                pt.month,
                str(quantize_money(pt.income)),
                str(quantize_money(pt.expenses)),
                str(quantize_money(pt.net_cash_flow)),
            ]
        )

    writer.writerow([])
    writer.writerow(["年度分類支出"])
    writer.writerow(["分類", "支出金額", "佔比(%)"])
    for item in summary.category_breakdown:
        writer.writerow(
            [
                item.category_name,
                str(quantize_money(item.total)),
                f"{item.percentage:.1f}",
            ]
        )

    return "\ufeff" + buf.getvalue()
