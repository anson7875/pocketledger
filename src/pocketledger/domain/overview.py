"""Pure domain helpers for calendar-month ranges and Monthly Overview breakdown."""

import calendar
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import date
from decimal import ROUND_HALF_UP, Decimal

from pocketledger.domain.errors import ValidationError
from pocketledger.domain.money import ZERO, quantize_money

PERCENT_SCALE = Decimal("0.1")
HUNDRED = Decimal("100")


@dataclass(frozen=True, slots=True)
class CategoryBreakdownItem:
    """Aggregated expense summary for one Category within a month."""

    category_id: int
    category_name: str
    total: Decimal
    percentage: Decimal


def parse_month_param(month: str | None, today: date | None = None) -> tuple[int, int]:
    """Parse a YYYY-MM month string or default to today's year and month."""
    if month is None or not month.strip():
        ref = today or date.today()
        return ref.year, ref.month

    cleaned = month.strip()
    parts = cleaned.split("-")
    if len(parts) != 2 or len(parts[0]) != 4 or len(parts[1]) != 2:
        raise ValidationError("月份格式必須為 YYYY-MM（例如 2026-12）。")
    try:
        year = int(parts[0])
        month_num = int(parts[1])
    except ValueError as exc:
        raise ValidationError("月份格式必須為 YYYY-MM（例如 2026-12）。") from exc

    if not (1900 <= year <= 2100 and 1 <= month_num <= 12):
        raise ValidationError("月份數值超出有效範圍。")
    return year, month_num


def format_month_key(year: int, month: int) -> str:
    """Format (year, month) as YYYY-MM."""
    return f"{year:04d}-{month:02d}"


def month_date_range(year: int, month: int) -> tuple[date, date]:
    """Return inclusive (first_day, last_day) dates for the given calendar month."""
    _, last_day = calendar.monthrange(year, month)
    return date(year, month, 1), date(year, month, last_day)


def shift_month(year: int, month: int, delta: int) -> str:
    """Shift a calendar month by delta months and return YYYY-MM."""
    total_months = year * 12 + (month - 1) + delta
    shifted_year, shifted_zero_month = divmod(total_months, 12)
    return format_month_key(shifted_year, shifted_zero_month + 1)


def compute_category_breakdown(
    expenses: Sequence[tuple[int, str, Decimal]],
    total_expenses: Decimal,
) -> list[CategoryBreakdownItem]:
    """Aggregate Expense amounts by Category with Decimal percentages."""
    if not expenses or total_expenses <= ZERO:
        return []

    totals_by_cat: dict[int, tuple[str, Decimal]] = {}
    for cat_id, cat_name, amount in expenses:
        q_amount = quantize_money(amount)
        if cat_id in totals_by_cat:
            prev_name, prev_total = totals_by_cat[cat_id]
            totals_by_cat[cat_id] = (prev_name, prev_total + q_amount)
        else:
            totals_by_cat[cat_id] = (cat_name, q_amount)

    items: list[CategoryBreakdownItem] = []
    for cat_id, (cat_name, cat_total) in totals_by_cat.items():
        pct = ((cat_total * HUNDRED) / total_expenses).quantize(
            PERCENT_SCALE, rounding=ROUND_HALF_UP
        )
        items.append(
            CategoryBreakdownItem(
                category_id=cat_id,
                category_name=cat_name,
                total=quantize_money(cat_total),
                percentage=pct,
            )
        )

    items.sort(key=lambda item: (-item.total, item.category_name))
    return items
