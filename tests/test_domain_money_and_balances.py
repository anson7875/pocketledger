"""Unit tests for Decimal money precision and Account balance calculations."""

from decimal import Decimal

import pytest

from pocketledger.domain.balances import calculate_account_balance
from pocketledger.domain.money import format_money, quantize_money


def test_quantize_money_accepts_decimal_str_int_and_rounds_half_up() -> None:
    assert quantize_money(Decimal("12.345")) == Decimal("12.35")
    assert quantize_money("100") == Decimal("100.00")
    assert quantize_money(42) == Decimal("42.00")


def test_quantize_money_rejects_float_and_bool() -> None:
    with pytest.raises(TypeError):
        quantize_money(12.34)  # type: ignore[arg-type]
    with pytest.raises(TypeError):
        quantize_money(True)


def test_format_money_handles_hkd_and_negative_amounts() -> None:
    assert format_money(Decimal("12450")) == "HK$ 12,450.00"
    assert format_money(Decimal("-450.5")) == "-HK$ 450.50"
    assert format_money(Decimal("88.10"), "USD") == "USD 88.10"


def test_calculate_account_balance_formula() -> None:
    # Credit card starts at 0, spends 600, then receives a 600 transfer inflow
    owed = calculate_account_balance(Decimal("0"), inflows=Decimal("0"), outflows=Decimal("600"))
    assert owed == Decimal("-600.00")

    cleared = calculate_account_balance(
        Decimal("0"), inflows=Decimal("600.00"), outflows=Decimal("600.00")
    )
    assert cleared == Decimal("0.00")
