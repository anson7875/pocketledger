"""Pure domain calculation for Monthly Budget status and remaining balance."""

from dataclasses import dataclass
from decimal import ROUND_HALF_UP, Decimal
from enum import StrEnum

from pocketledger.domain.money import quantize_money

PERCENT_SCALE = Decimal("0.1")
HUNDRED = Decimal("100")
HUNDRED_PCT = Decimal("100.0")
WARNING_THRESHOLD_PCT = Decimal("80.0")


class BudgetStatus(StrEnum):
    """Health status of Monthly Budget utilization."""

    OK = "ok"
    WARNING = "warning"
    EXCEEDED = "exceeded"


@dataclass(frozen=True, slots=True)
class MonthlyBudgetSummary:
    """Computed Monthly Budget metrics using exact Decimal arithmetic."""

    budget_amount: Decimal
    spent_amount: Decimal
    remaining_amount: Decimal
    usage_percentage: Decimal
    bar_width_percentage: Decimal
    status: BudgetStatus


def compute_budget_summary(
    budget_amount: Decimal,
    spent_amount: Decimal,
) -> MonthlyBudgetSummary:
    """Compute remaining allowance, utilization percentage, and warning/exceeded status."""
    q_budget = quantize_money(budget_amount)
    q_spent = quantize_money(spent_amount)
    remaining = quantize_money(q_budget - q_spent)

    raw_pct = ((q_spent * HUNDRED) / q_budget).quantize(PERCENT_SCALE, rounding=ROUND_HALF_UP)
    usage_pct = max(Decimal("0.0"), raw_pct)
    bar_width = min(HUNDRED_PCT, usage_pct)

    if q_spent > q_budget:
        status = BudgetStatus.EXCEEDED
    elif usage_pct >= WARNING_THRESHOLD_PCT:
        status = BudgetStatus.WARNING
    else:
        status = BudgetStatus.OK

    return MonthlyBudgetSummary(
        budget_amount=q_budget,
        spent_amount=q_spent,
        remaining_amount=remaining,
        usage_percentage=usage_pct,
        bar_width_percentage=bar_width,
        status=status,
    )
