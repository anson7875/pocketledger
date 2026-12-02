"""Application service layer for Monthly Overview aggregation."""

from dataclasses import dataclass
from datetime import date
from decimal import Decimal

from sqlalchemy.orm import Session

from pocketledger.db.models import TransactionType
from pocketledger.domain.budget import MonthlyBudgetSummary, compute_budget_summary
from pocketledger.domain.money import ZERO, quantize_money
from pocketledger.domain.overview import (
    CategoryBreakdownItem,
    compute_category_breakdown,
    format_month_key,
    parse_month_param,
    shift_month,
)
from pocketledger.services.accounts import convert_balance_to_base, list_accounts
from pocketledger.services.budget import get_monthly_budget
from pocketledger.services.transactions import TransactionView, list_transactions


@dataclass(frozen=True, slots=True)
class MonthlyOverviewView:
    """Monthly cash-flow summary combined with live total active Account balance."""

    month: str
    prev_month: str
    next_month: str
    currency: str
    total_account_balance: Decimal
    total_income: Decimal
    total_expenses: Decimal
    net_cash_flow: Decimal
    budget: MonthlyBudgetSummary | None
    category_breakdown: list[CategoryBreakdownItem]
    recent_transactions: list[TransactionView]


def get_monthly_overview(
    db: Session,
    *,
    month: str | None = None,
    currency: str = "HKD",
    recent_limit: int = 8,
    today: date | None = None,
) -> MonthlyOverviewView:
    """Build Monthly Overview for a calendar month, excluding Transfers from totals."""
    year, month_num = parse_month_param(month, today=today)
    month_key = format_month_key(year, month_num)

    active_accounts = list_accounts(db, include_archived=False)
    total_account_balance = quantize_money(
        sum(
            (
                convert_balance_to_base(db, acct.balance, acct.currency, currency)
                for acct in active_accounts
            ),
            start=ZERO,
        )
    )

    month_txs = list_transactions(db, month=month_key)

    total_income = ZERO
    total_expenses = ZERO
    expense_rows: list[tuple[int, str, Decimal]] = []

    for tx in month_txs:
        if tx.transaction_type == TransactionType.INCOME:
            total_income += tx.base_amount
        elif tx.transaction_type == TransactionType.EXPENSE:
            total_expenses += tx.base_amount
            if tx.category_id is not None:
                expense_rows.append((tx.category_id, tx.category_name or "其他", tx.base_amount))

    total_income = quantize_money(total_income)
    total_expenses = quantize_money(total_expenses)
    net_cash_flow = quantize_money(total_income - total_expenses)
    breakdown = compute_category_breakdown(expense_rows, total_expenses)
    budget_amount = get_monthly_budget(db)
    budget_summary = (
        compute_budget_summary(budget_amount, total_expenses) if budget_amount is not None else None
    )

    return MonthlyOverviewView(
        month=month_key,
        prev_month=shift_month(year, month_num, -1),
        next_month=shift_month(year, month_num, 1),
        currency=currency,
        total_account_balance=total_account_balance,
        total_income=total_income,
        total_expenses=total_expenses,
        net_cash_flow=net_cash_flow,
        budget=budget_summary,
        category_breakdown=breakdown,
        recent_transactions=month_txs[:recent_limit],
    )
