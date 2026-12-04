"""Application service layer for Net Worth history, comparisons, and Annual Summary."""

from datetime import date
from decimal import Decimal

from sqlalchemy import inspect, select
from sqlalchemy.orm import Session

from pocketledger.db.models import Account, Category, Transaction, TransactionType
from pocketledger.domain.analytics import (
    AnalyticsOverview,
    AnnualSummary,
    CurrencyHolding,
    build_annual_summary,
    build_monthly_comparison,
    build_net_worth_trend,
    parse_months_range,
    parse_year_param,
    recent_month_keys,
)
from pocketledger.domain.balances import calculate_account_balance
from pocketledger.domain.errors import NotFoundError
from pocketledger.domain.fx import convert_amount, normalize_currency
from pocketledger.domain.money import ZERO, quantize_money
from pocketledger.domain.overview import format_month_key, month_date_range
from pocketledger.services import fx as fx_service


def _has_table(db: Session, table_name: str) -> bool:
    return inspect(db.get_bind()).has_table(table_name)


def _convert_as_of(
    db: Session,
    amount: Decimal,
    currency: str,
    base_currency: str,
    as_of_date: date,
) -> Decimal:
    q_amount = quantize_money(amount)
    norm_cur = normalize_currency(currency)
    norm_base = normalize_currency(base_currency)
    if q_amount == ZERO or norm_cur == norm_base:
        return q_amount
    try:
        rate = fx_service.resolve_rate(
            db,
            from_currency=norm_cur,
            to_currency=norm_base,
            as_of_date=as_of_date,
        )
    except NotFoundError:
        return q_amount
    return convert_amount(q_amount, rate)


def _tx_base_amount(amount: Decimal, base_amount: Decimal | None) -> Decimal:
    return quantize_money(base_amount) if base_amount is not None else quantize_money(amount)


def _apply_tx_to_flows(
    flows: dict[int, list[Decimal]],
    tx_type: str,
    account_id: int,
    to_account_id: int | None,
    raw_amount: Decimal,
    raw_to_amount: Decimal | None,
) -> None:
    amount = quantize_money(raw_amount)
    if tx_type == TransactionType.INCOME.value:
        flows.setdefault(account_id, [ZERO, ZERO])[0] += amount
    elif tx_type == TransactionType.EXPENSE.value:
        flows.setdefault(account_id, [ZERO, ZERO])[1] += amount
    elif tx_type == TransactionType.TRANSFER.value:
        flows.setdefault(account_id, [ZERO, ZERO])[1] += amount
        if to_account_id is not None:
            credited = quantize_money(raw_to_amount) if raw_to_amount is not None else amount
            flows.setdefault(to_account_id, [ZERO, ZERO])[0] += credited


def get_analytics_overview(
    db: Session,
    *,
    months: int = 6,
    base_currency: str = "HKD",
    today: date | None = None,
) -> AnalyticsOverview:
    """Compute multi-month Net Worth history and Income vs Expense comparison."""
    resolved_months = parse_months_range(months)
    norm_base = normalize_currency(base_currency)
    month_tuples = recent_month_keys(resolved_months, today=today)
    first_start, _ = month_date_range(month_tuples[0][0], month_tuples[0][1])
    _, last_end = month_date_range(month_tuples[-1][0], month_tuples[-1][1])

    active_accounts: list[Account] = []
    if _has_table(db, "accounts"):
        active_accounts = list(
            db.execute(
                select(Account).where(Account.is_archived.is_(False)).order_by(Account.id.asc())
            )
            .scalars()
            .all()
        )

    tx_rows: list[tuple[str, int, int | None, Decimal, Decimal | None, date]] = []
    if _has_table(db, "transactions"):
        raw_rows = db.execute(
            select(
                Transaction.transaction_type,
                Transaction.account_id,
                Transaction.to_account_id,
                Transaction.amount,
                Transaction.to_amount,
                Transaction.occurred_on,
            )
            .where(Transaction.occurred_on <= last_end)
            .order_by(Transaction.occurred_on.asc(), Transaction.id.asc())
        ).all()
        tx_rows = [
            (str(t_type), int(acc_id), to_acc_id, amt, to_amt, occ_on)
            for t_type, acc_id, to_acc_id, amt, to_amt, occ_on in raw_rows
        ]

    # Single chronological pass over cumulative flows for month-end Net Worth snapshots
    flows: dict[int, list[Decimal]] = {}
    tx_idx = 0
    num_txs = len(tx_rows)
    raw_net_worth_points: list[tuple[str, Decimal, Decimal]] = []
    final_currency_buckets: dict[str, list[Decimal | int]] = {}
    last_month_idx = len(month_tuples) - 1

    for idx, (year, month_num) in enumerate(month_tuples):
        month_key = format_month_key(year, month_num)
        _, month_end = month_date_range(year, month_num)
        while tx_idx < num_txs and tx_rows[tx_idx][5] <= month_end:
            t_type, acc_id, to_acc_id, amt, to_amt, _ = tx_rows[tx_idx]
            _apply_tx_to_flows(flows, t_type, acc_id, to_acc_id, amt, to_amt)
            tx_idx += 1

        month_assets = ZERO
        month_liabilities = ZERO
        for acct in active_accounts:
            inflows, outflows = flows.get(acct.id, [ZERO, ZERO])
            native_balance = calculate_account_balance(
                initial_balance=acct.initial_balance,
                inflows=inflows,
                outflows=outflows,
            )
            acct_cur = normalize_currency(acct.currency)
            base_val = _convert_as_of(db, native_balance, acct_cur, norm_base, month_end)
            asset_part = base_val if base_val >= ZERO else ZERO
            liability_part = abs(base_val) if base_val < ZERO else ZERO
            month_assets += asset_part
            month_liabilities += liability_part

            if idx == last_month_idx:
                cur_bucket = final_currency_buckets.setdefault(
                    acct_cur, [ZERO, ZERO, ZERO, ZERO, 0]
                )
                cur_bucket[0] = Decimal(cur_bucket[0]) + native_balance
                cur_bucket[1] = Decimal(cur_bucket[1]) + base_val
                cur_bucket[2] = Decimal(cur_bucket[2]) + asset_part
                cur_bucket[3] = Decimal(cur_bucket[3]) + liability_part
                cur_bucket[4] = int(cur_bucket[4]) + 1

        raw_net_worth_points.append(
            (month_key, quantize_money(month_assets), quantize_money(month_liabilities))
        )

    currency_breakdown = [
        CurrencyHolding(
            currency=cur,
            native_balance=quantize_money(Decimal(vals[0])),
            base_balance=quantize_money(Decimal(vals[1])),
            assets_base=quantize_money(Decimal(vals[2])),
            liabilities_base=quantize_money(Decimal(vals[3])),
            account_count=int(vals[4]),
        )
        for cur, vals in final_currency_buckets.items()
    ]
    currency_breakdown.sort(
        key=lambda item: (item.currency != norm_base, -abs(item.base_balance), item.currency)
    )

    net_worth_trend = build_net_worth_trend(
        norm_base,
        resolved_months,
        raw_net_worth_points,
        currency_breakdown,
    )

    # Multi-month Income vs Expense comparison (Transfers excluded)
    monthly_totals: dict[str, list[Decimal]] = {
        format_month_key(y, m): [ZERO, ZERO] for y, m in month_tuples
    }
    if _has_table(db, "transactions"):
        cashflow_rows = db.execute(
            select(
                Transaction.transaction_type,
                Transaction.amount,
                Transaction.base_amount,
                Transaction.occurred_on,
            ).where(
                Transaction.occurred_on >= first_start,
                Transaction.occurred_on <= last_end,
                Transaction.transaction_type.in_(
                    [TransactionType.INCOME.value, TransactionType.EXPENSE.value]
                ),
            )
        ).all()
        for t_type, amt, base_amt, occ_on in cashflow_rows:
            month_key = occ_on.strftime("%Y-%m")
            month_bucket = monthly_totals.get(month_key)
            if month_bucket is None:
                continue
            resolved_amt = _tx_base_amount(amt, base_amt)
            if t_type == TransactionType.INCOME.value:
                month_bucket[0] += resolved_amt
            elif t_type == TransactionType.EXPENSE.value:
                month_bucket[1] += resolved_amt

    raw_comparison = [
        (format_month_key(y, m), vals[0], vals[1])
        for y, m in month_tuples
        for vals in [monthly_totals[format_month_key(y, m)]]
    ]
    comparison = build_monthly_comparison(norm_base, resolved_months, raw_comparison)

    return AnalyticsOverview(
        currency=norm_base,
        months=resolved_months,
        net_worth=net_worth_trend,
        monthly_comparison=comparison,
    )


def get_annual_summary(
    db: Session,
    *,
    year: int | None = None,
    base_currency: str = "HKD",
    today: date | None = None,
) -> AnnualSummary:
    """Build full calendar-year cash-flow and Category summary in Base Currency."""
    target_year = parse_year_param(year, today=today)
    norm_base = normalize_currency(base_currency)
    year_start = date(target_year, 1, 1)
    year_end = date(target_year, 12, 31)

    month_keys = [format_month_key(target_year, m) for m in range(1, 13)]
    monthly_buckets: dict[str, list[Decimal]] = {key: [ZERO, ZERO] for key in month_keys}
    category_expenses: list[tuple[int, str, Decimal]] = []

    if _has_table(db, "transactions"):
        rows = db.execute(
            select(
                Transaction.transaction_type,
                Transaction.amount,
                Transaction.base_amount,
                Transaction.occurred_on,
                Transaction.category_id,
                Category.name,
            )
            .outerjoin(Category, Transaction.category_id == Category.id)
            .where(
                Transaction.occurred_on >= year_start,
                Transaction.occurred_on <= year_end,
                Transaction.transaction_type.in_(
                    [TransactionType.INCOME.value, TransactionType.EXPENSE.value]
                ),
            )
        ).all()
        for t_type, amt, base_amt, occ_on, cat_id, cat_name in rows:
            month_key = occ_on.strftime("%Y-%m")
            bucket = monthly_buckets.get(month_key)
            if bucket is None:
                continue
            resolved_amt = _tx_base_amount(amt, base_amt)
            if t_type == TransactionType.INCOME.value:
                bucket[0] += resolved_amt
            elif t_type == TransactionType.EXPENSE.value:
                bucket[1] += resolved_amt
                if cat_id is not None:
                    category_expenses.append((int(cat_id), cat_name or "其他", resolved_amt))

    monthly_raw = [(key, monthly_buckets[key][0], monthly_buckets[key][1]) for key in month_keys]
    return build_annual_summary(target_year, norm_base, monthly_raw, category_expenses)
