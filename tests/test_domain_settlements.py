"""Unit tests for Net Balance calculation and minimum-transfer Settlement Plans."""

from decimal import Decimal

from pocketledger.domain.money import ZERO
from pocketledger.domain.settlements import (
    calculate_net_balances,
    compute_settlement_plan,
    format_settlement_summary,
)


def test_net_balances_and_cycle_cancellation() -> None:
    members = [(1, "我", True), (2, "Alex", False), (3, "Ben", False)]
    # 3-member 100 each paid in a cycle -> everyone nets to 0.00 -> 0 transfers
    expenses = [
        (1, Decimal("300.00"), [(1, Decimal("100")), (2, Decimal("100")), (3, Decimal("100"))]),
        (2, Decimal("300.00"), [(1, Decimal("100")), (2, Decimal("100")), (3, Decimal("100"))]),
        (3, Decimal("300.00"), [(1, Decimal("100")), (2, Decimal("100")), (3, Decimal("100"))]),
    ]
    balances = calculate_net_balances(members=members, expenses=expenses, settlements=[])
    assert sum((b.net_balance for b in balances), start=ZERO) == ZERO
    assert all(b.net_balance == ZERO for b in balances)
    assert compute_settlement_plan(balances) == []


def test_minimum_transfer_greedy_and_exact_pair_matching() -> None:
    # 4 members: #1 (+200), #2 (+100), #3 (-200), #4 (-100) -> 2 exact transfers (not 3)
    members = [(1, "我", True), (2, "Alex", False), (3, "Ben", False), (4, "Cara", False)]
    expenses = [
        (1, Decimal("300.00"), [(1, Decimal("100")), (3, Decimal("200"))]),
        (2, Decimal("200.00"), [(2, Decimal("100")), (4, Decimal("100"))]),
    ]
    balances = calculate_net_balances(members=members, expenses=expenses, settlements=[])
    assert sum((b.net_balance for b in balances), start=ZERO) == ZERO

    plan = compute_settlement_plan(balances)
    assert len(plan) == 2
    assert {(t.from_member_id, t.to_member_id, t.amount) for t in plan} == {
        (3, 1, Decimal("200.00")),
        (4, 2, Decimal("100.00")),
    }

    # Applying the plan settles all balances to 0.00
    settled_tuples = [(t.from_member_id, t.to_member_id, t.amount) for t in plan]
    after = calculate_net_balances(members=members, expenses=expenses, settlements=settled_tuples)
    assert all(b.net_balance == ZERO for b in after)


def test_format_settlement_summary_pending_and_settled() -> None:
    members = [(1, "我", True), (2, "Alex", False), (3, "Ben", False)]
    expenses = [
        (1, Decimal("600.00"), [(1, Decimal("200")), (2, Decimal("200")), (3, Decimal("200"))]),
    ]
    balances = calculate_net_balances(members=members, expenses=expenses, settlements=[])
    plan = compute_settlement_plan(balances)
    text_pending = format_settlement_summary(
        group_name="週末聚餐",
        currency="HKD",
        total_spent=Decimal("600.00"),
        plan=plan,
    )
    assert "【週末聚餐】分帳結算" in text_pending
    assert "Alex → 我：HK$ 200.00" in text_pending
    assert "Ben → 我：HK$ 200.00" in text_pending

    text_settled = format_settlement_summary(
        group_name="週末聚餐",
        currency="HKD",
        total_spent=Decimal("600.00"),
        plan=[],
    )
    assert "所有成員帳目已結清" in text_settled
