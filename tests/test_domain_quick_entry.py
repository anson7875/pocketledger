"""Unit tests for the pure Quick Entry shorthand text parser."""

from decimal import Decimal

import pytest

from pocketledger.db.models import TransactionType
from pocketledger.domain.errors import ValidationError
from pocketledger.domain.quick_entry import parse_quick_entry_text


def test_parse_expense_standard_and_permuted_token_orders() -> None:
    p1 = parse_quick_entry_text("晚餐 240 #餐飲 @現金")
    assert p1.transaction_type == TransactionType.EXPENSE
    assert p1.amount == Decimal("240.00")
    assert p1.note == "晚餐"
    assert p1.category_name == "餐飲"
    assert p1.account_name == "現金"

    p2 = parse_quick_entry_text("#餐飲 @現金 65.5 港式 午餐")
    assert p2.transaction_type == TransactionType.EXPENSE
    assert p2.amount == Decimal("65.50")
    assert p2.note == "港式 午餐"
    assert p2.category_name == "餐飲"
    assert p2.account_name == "現金"

    p3 = parse_quick_entry_text("咖啡 $42")
    assert p3.amount == Decimal("42.00")
    assert p3.note == "咖啡"
    assert p3.category_name is None
    assert p3.account_name is None

    p4 = parse_quick_entry_text("HK$1,250.5 買鞋")
    assert p4.amount == Decimal("1250.50")
    assert p4.note == "買鞋"

    p5 = parse_quick_entry_text("88")
    assert p5.amount == Decimal("88.00")
    assert p5.note == ""


def test_parse_income_with_leading_plus_or_amount_plus() -> None:
    p1 = parse_quick_entry_text("+薪水 18000 #薪資 @銀行")
    assert p1.transaction_type == TransactionType.INCOME
    assert p1.amount == Decimal("18000.00")
    assert p1.note == "薪水"
    assert p1.category_name == "薪資"
    assert p1.account_name == "銀行"

    p2 = parse_quick_entry_text("獎金 +3,500.25 #獎金")
    assert p2.transaction_type == TransactionType.INCOME
    assert p2.amount == Decimal("3500.25")
    assert p2.note == "獎金"
    assert p2.category_name == "獎金"

    p3 = parse_quick_entry_text("+ 500 退稅")
    assert p3.transaction_type == TransactionType.INCOME
    assert p3.amount == Decimal("500.00")
    assert p3.note == "退稅"


@pytest.mark.parametrize(
    "bad_input",
    [
        "",
        "   ",
        "+",
        "午餐 #餐飲",
        "午餐 0 #餐飲",
        "午餐 -50 #餐飲",
        "午餐 100 200",
        "午餐 100 #",
        "午餐 100 @",
        "午餐 100 #餐飲 #娛樂",
        "午餐 100 @現金 @銀行",
    ],
)
def test_parse_quick_entry_rejects_invalid_inputs(bad_input: str) -> None:
    with pytest.raises(ValidationError):
        parse_quick_entry_text(bad_input)
