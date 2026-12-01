"""Unit tests for calendar-month helpers and Category spending breakdown."""

from datetime import date
from decimal import Decimal

import pytest

from pocketledger.domain.errors import ValidationError
from pocketledger.domain.overview import (
    compute_category_breakdown,
    month_date_range,
    parse_month_param,
    shift_month,
)


def test_parse_month_param_defaults_and_validates() -> None:
    assert parse_month_param(None, today=date(2026, 12, 1)) == (2026, 12)
    assert parse_month_param("2026-02") == (2026, 2)

    with pytest.raises(ValidationError):
        parse_month_param("2026-13")
    with pytest.raises(ValidationError):
        parse_month_param("2026/12")


def test_month_date_range_handles_leap_year_and_shift() -> None:
    assert month_date_range(2024, 2) == (date(2024, 2, 1), date(2024, 2, 29))
    assert month_date_range(2026, 12) == (date(2026, 12, 1), date(2026, 12, 31))
    assert shift_month(2026, 1, -1) == "2025-12"
    assert shift_month(2026, 12, 1) == "2027-01"


def test_compute_category_breakdown_aggregates_and_sorts() -> None:
    expenses = [
        (1, "餐飲", Decimal("200.00")),
        (1, "餐飲", Decimal("100.00")),
        (2, "交通", Decimal("100.00")),
    ]
    breakdown = compute_category_breakdown(expenses, Decimal("400.00"))
    assert len(breakdown) == 2
    assert breakdown[0].category_name == "餐飲"
    assert breakdown[0].total == Decimal("300.00")
    assert breakdown[0].percentage == Decimal("75.0")
    assert breakdown[1].category_name == "交通"
    assert breakdown[1].percentage == Decimal("25.0")
