"""Unit tests for pure Group Expense splitting and integer-default rounding."""

from decimal import Decimal

import pytest

from pocketledger.db.models import RoundingMode, SplitMode
from pocketledger.domain.errors import ValidationError
from pocketledger.domain.splitting import SplitInput, calculate_expense_splits


def test_equal_integer_default_rounding_and_payer_absorption() -> None:
    # HK$100 / 3 -> friends pay 34.00 each, payer absorbs 32.00
    splits = calculate_expense_splits(
        total_amount=Decimal("100.00"),
        payer_member_id=1,
        split_mode=SplitMode.EQUAL,
        rounding_mode=RoundingMode.INTEGER,
        participants=[SplitInput(1), SplitInput(2), SplitInput(3)],
    )
    assert splits == {
        1: Decimal("32.00"),
        2: Decimal("34.00"),
        3: Decimal("34.00"),
    }
    assert sum(splits.values()) == Decimal("100.00")

    # HK$100.50 / 3 -> friends pay 34.00 each, payer absorbs 32.50
    splits_cents = calculate_expense_splits(
        total_amount=Decimal("100.50"),
        payer_member_id=1,
        split_mode=SplitMode.EQUAL,
        rounding_mode=RoundingMode.INTEGER,
        participants=[SplitInput(1), SplitInput(2), SplitInput(3)],
    )
    assert splits_cents == {
        1: Decimal("32.50"),
        2: Decimal("34.00"),
        3: Decimal("34.00"),
    }
    assert sum(splits_cents.values()) == Decimal("100.50")

    # Evenly divisible HK$600 / 3 -> 200 each
    splits_even = calculate_expense_splits(
        total_amount=Decimal("600.00"),
        payer_member_id=1,
        split_mode=SplitMode.EQUAL,
        rounding_mode=RoundingMode.INTEGER,
        participants=[SplitInput(1), SplitInput(2), SplitInput(3)],
    )
    assert splits_even == {
        1: Decimal("200.00"),
        2: Decimal("200.00"),
        3: Decimal("200.00"),
    }


def test_integer_default_negative_payer_safeguard_and_payer_absent() -> None:
    # HK$1 / 4 people -> ceiling non-payers would yield -2.00 for payer; fallback to 1/0/0/0
    tiny = calculate_expense_splits(
        total_amount=Decimal("1.00"),
        payer_member_id=1,
        split_mode=SplitMode.EQUAL,
        rounding_mode=RoundingMode.INTEGER,
        participants=[SplitInput(1), SplitInput(2), SplitInput(3), SplitInput(4)],
    )
    assert tiny == {
        1: Decimal("1.00"),
        2: Decimal("0.00"),
        3: Decimal("0.00"),
        4: Decimal("0.00"),
    }
    assert all(val >= Decimal("0.00") for val in tiny.values())
    assert sum(tiny.values()) == Decimal("1.00")

    # Payer not among participants -> deterministic integer largest-remainder
    absent = calculate_expense_splits(
        total_amount=Decimal("100.00"),
        payer_member_id=99,
        split_mode=SplitMode.EQUAL,
        rounding_mode=RoundingMode.INTEGER,
        participants=[SplitInput(1), SplitInput(2), SplitInput(3)],
    )
    assert absent == {
        1: Decimal("34.00"),
        2: Decimal("33.00"),
        3: Decimal("33.00"),
    }


def test_equal_exact_cent_and_shares_modes() -> None:
    exact_cent = calculate_expense_splits(
        total_amount=Decimal("100.00"),
        payer_member_id=1,
        split_mode=SplitMode.EQUAL,
        rounding_mode=RoundingMode.EXACT_CENT,
        participants=[SplitInput(1), SplitInput(2), SplitInput(3)],
    )
    assert exact_cent == {
        1: Decimal("33.34"),
        2: Decimal("33.33"),
        3: Decimal("33.33"),
    }

    # Shares 2:1 on HK$100 integer-default -> friend (1/3=33.33 -> 34.00), payer absorbs 66.00
    shares_int = calculate_expense_splits(
        total_amount=Decimal("100.00"),
        payer_member_id=1,
        split_mode=SplitMode.SHARES,
        rounding_mode=RoundingMode.INTEGER,
        participants=[
            SplitInput(1, shares=Decimal("2")),
            SplitInput(2, shares=Decimal("1")),
        ],
    )
    assert shares_int == {1: Decimal("66.00"), 2: Decimal("34.00")}

    # Shares 2:1 exact_cent -> 66.67 / 33.33
    shares_cent = calculate_expense_splits(
        total_amount=Decimal("100.00"),
        payer_member_id=1,
        split_mode=SplitMode.SHARES,
        rounding_mode=RoundingMode.EXACT_CENT,
        participants=[
            SplitInput(1, shares=Decimal("2")),
            SplitInput(2, shares=Decimal("1")),
        ],
    )
    assert shares_cent == {1: Decimal("66.67"), 2: Decimal("33.33")}


def test_exact_mode_validates_sum_and_non_negative() -> None:
    ok = calculate_expense_splits(
        total_amount=Decimal("250.00"),
        payer_member_id=1,
        split_mode=SplitMode.EXACT,
        rounding_mode=RoundingMode.INTEGER,
        participants=[
            SplitInput(1, exact_amount=Decimal("150.00")),
            SplitInput(2, exact_amount=Decimal("100.00")),
        ],
    )
    assert ok == {1: Decimal("150.00"), 2: Decimal("100.00")}

    with pytest.raises(ValidationError):
        calculate_expense_splits(
            total_amount=Decimal("250.00"),
            payer_member_id=1,
            split_mode=SplitMode.EXACT,
            rounding_mode=RoundingMode.INTEGER,
            participants=[
                SplitInput(1, exact_amount=Decimal("150.00")),
                SplitInput(2, exact_amount=Decimal("99.00")),
            ],
        )

    with pytest.raises(ValidationError):
        calculate_expense_splits(
            total_amount=Decimal("100.00"),
            payer_member_id=1,
            split_mode=SplitMode.EXACT,
            rounding_mode=RoundingMode.INTEGER,
            participants=[
                SplitInput(1, exact_amount=Decimal("110.00")),
                SplitInput(2, exact_amount=Decimal("-10.00")),
            ],
        )
