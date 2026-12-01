"""Application service layer for Recurring Income and Expense rule CRUD and materialization."""

from dataclasses import dataclass
from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import select
from sqlalchemy.orm import Session

from pocketledger.db.models import (
    Account,
    Category,
    RecurringFrequency,
    RecurringRule,
    Transaction,
    TransactionType,
)
from pocketledger.domain.errors import NotFoundError, ValidationError
from pocketledger.domain.money import ZERO, quantize_money
from pocketledger.domain.recurring import (
    first_occurrence_on_or_after,
    format_schedule_label,
    next_occurrence_after,
    validate_schedule_params,
)

_MAX_CATCHUP_OCCURRENCES = 120


@dataclass(frozen=True, slots=True)
class RecurringRuleView:
    """Recurring Rule enriched with Account, Category, and schedule display labels."""

    id: int
    name: str
    transaction_type: TransactionType
    account_id: int
    account_name: str
    category_id: int
    category_name: str
    amount: Decimal
    currency: str
    frequency: RecurringFrequency
    day_of_month: int | None
    weekday: int | None
    nth_weekday: int | None
    schedule_label: str
    start_on: date
    next_run_on: date
    is_active: bool
    created_at: datetime
    updated_at: datetime


def _normalize_name(name: str) -> str:
    cleaned = name.strip()
    if not cleaned:
        raise ValidationError("定期項目名稱不可為空。")
    if len(cleaned) > 120:
        raise ValidationError("定期項目名稱不可超過 120 個字元。")
    return cleaned


def _validate_rule_refs(
    db: Session,
    *,
    tx_type: TransactionType,
    account_id: int,
    category_id: int,
    amount: Decimal,
    check_account_active: bool,
    check_category_active: bool,
) -> tuple[Account, Category, Decimal]:
    if tx_type not in (TransactionType.EXPENSE, TransactionType.INCOME):
        raise ValidationError("定期重複規則目前僅支援支出與收入。")

    q_amount = quantize_money(amount)
    if q_amount <= ZERO:
        raise ValidationError("定期金額必須大於 0。")

    account = db.get(Account, account_id)
    if account is None:
        raise NotFoundError(f"找不到帳戶（ID: {account_id}）。")
    if check_account_active and account.is_archived:
        raise ValidationError("已封存的帳戶無法建立定期規則。")

    category = db.get(Category, category_id)
    if category is None:
        raise NotFoundError(f"找不到分類（ID: {category_id}）。")
    if check_category_active and category.is_archived:
        raise ValidationError("已封存的分類無法用於定期規則。")
    if category.category_type != tx_type.value:
        raise ValidationError("分類類型與定期收支類型不相符。")

    return account, category, q_amount


def _hydrate_views(db: Session, rows: list[RecurringRule]) -> list[RecurringRuleView]:
    if not rows:
        return []
    account_ids = {r.account_id for r in rows}
    category_ids = {r.category_id for r in rows}
    account_names = dict(
        db.execute(select(Account.id, Account.name).where(Account.id.in_(account_ids))).all()
    )
    category_names = dict(
        db.execute(select(Category.id, Category.name).where(Category.id.in_(category_ids))).all()
    )
    views: list[RecurringRuleView] = []
    for r in rows:
        freq = RecurringFrequency(r.frequency)
        views.append(
            RecurringRuleView(
                id=r.id,
                name=r.name,
                transaction_type=TransactionType(r.transaction_type),
                account_id=r.account_id,
                account_name=account_names.get(r.account_id, ""),
                category_id=r.category_id,
                category_name=category_names.get(r.category_id, ""),
                amount=r.amount,
                currency=r.currency,
                frequency=freq,
                day_of_month=r.day_of_month,
                weekday=r.weekday,
                nth_weekday=r.nth_weekday,
                schedule_label=format_schedule_label(
                    freq,
                    day_of_month=r.day_of_month,
                    weekday=r.weekday,
                    nth_weekday=r.nth_weekday,
                ),
                start_on=r.start_on,
                next_run_on=r.next_run_on,
                is_active=r.is_active,
                created_at=r.created_at,
                updated_at=r.updated_at,
            )
        )
    return views


def list_recurring_rules(
    db: Session,
    *,
    account_id: int | None = None,
) -> list[RecurringRuleView]:
    """List Recurring Rules ordered by active status and next_run_on."""
    stmt = select(RecurringRule).order_by(
        RecurringRule.is_active.desc(),
        RecurringRule.next_run_on.asc(),
        RecurringRule.id.desc(),
    )
    if account_id is not None:
        stmt = stmt.where(RecurringRule.account_id == account_id)
    rows = list(db.execute(stmt).scalars().all())
    return _hydrate_views(db, rows)


def get_recurring_rule(db: Session, rule_id: int) -> RecurringRuleView:
    """Fetch a single Recurring Rule by ID."""
    rule = db.get(RecurringRule, rule_id)
    if rule is None:
        raise NotFoundError(f"找不到定期收支規則（ID: {rule_id}）。")
    return _hydrate_views(db, [rule])[0]


def process_due_recurring_rules(db: Session, *, as_of: date | None = None) -> int:
    """Materialize any active due Recurring Rules up to as_of (default today), idempotently."""
    target_date = as_of or date.today()
    due_rules = list(
        db.execute(
            select(RecurringRule)
            .where(
                RecurringRule.is_active.is_(True),
                RecurringRule.next_run_on <= target_date,
            )
            .order_by(RecurringRule.next_run_on.asc(), RecurringRule.id.asc())
        )
        .scalars()
        .all()
    )
    if not due_rules:
        return 0

    account_ids = {r.account_id for r in due_rules}
    category_ids = {r.category_id for r in due_rules}
    accounts = {
        acc.id: acc
        for acc in db.execute(select(Account).where(Account.id.in_(account_ids))).scalars().all()
    }
    categories = {
        cat.id: cat
        for cat in db.execute(select(Category).where(Category.id.in_(category_ids))).scalars().all()
    }

    created_count = 0
    changed = False
    for rule in due_rules:
        account = accounts.get(rule.account_id)
        category = categories.get(rule.category_id)
        if account is None or account.is_archived or category is None or category.is_archived:
            continue

        freq = RecurringFrequency(rule.frequency)
        steps = 0
        while rule.next_run_on <= target_date and steps < _MAX_CATCHUP_OCCURRENCES:
            run_date = rule.next_run_on
            existing_id = db.execute(
                select(Transaction.id).where(
                    Transaction.recurring_rule_id == rule.id,
                    Transaction.occurred_on == run_date,
                )
            ).scalar_one_or_none()
            if existing_id is None:
                db.add(
                    Transaction(
                        transaction_type=rule.transaction_type,
                        account_id=rule.account_id,
                        to_account_id=None,
                        category_id=rule.category_id,
                        amount=rule.amount,
                        currency=rule.currency,
                        occurred_on=run_date,
                        note=rule.name[:200],
                        recurring_rule_id=rule.id,
                    )
                )
                created_count += 1

            rule.next_run_on = next_occurrence_after(
                freq,
                run_date,
                day_of_month=rule.day_of_month,
                weekday=rule.weekday,
                nth_weekday=rule.nth_weekday,
            )
            changed = True
            steps += 1

    if changed:
        db.commit()
    return created_count


def create_recurring_rule(
    db: Session,
    *,
    name: str,
    transaction_type: TransactionType,
    account_id: int,
    category_id: int,
    amount: Decimal,
    frequency: RecurringFrequency,
    day_of_month: int | None = None,
    weekday: int | None = None,
    nth_weekday: int | None = None,
    start_on: date | None = None,
    is_active: bool = True,
    auto_process_as_of: date | None = None,
) -> RecurringRuleView:
    """Create a validated Recurring Rule and materialize any occurrence already due today."""
    cleaned_name = _normalize_name(name)
    account, _, q_amount = _validate_rule_refs(
        db,
        tx_type=transaction_type,
        account_id=account_id,
        category_id=category_id,
        amount=amount,
        check_account_active=True,
        check_category_active=True,
    )
    norm_dom, norm_wd, norm_nth = validate_schedule_params(
        frequency,
        day_of_month=day_of_month,
        weekday=weekday,
        nth_weekday=nth_weekday,
    )
    effective_start = start_on or date.today()
    first_run = first_occurrence_on_or_after(
        frequency,
        effective_start,
        day_of_month=norm_dom,
        weekday=norm_wd,
        nth_weekday=norm_nth,
    )

    rule = RecurringRule(
        name=cleaned_name,
        transaction_type=transaction_type.value,
        account_id=account.id,
        category_id=category_id,
        amount=q_amount,
        currency=account.currency,
        frequency=frequency.value,
        day_of_month=norm_dom,
        weekday=norm_wd,
        nth_weekday=norm_nth,
        start_on=effective_start,
        next_run_on=first_run,
        is_active=is_active,
    )
    db.add(rule)
    db.commit()
    db.refresh(rule)

    if is_active:
        process_due_recurring_rules(db, as_of=auto_process_as_of)
        db.refresh(rule)

    return _hydrate_views(db, [rule])[0]


def update_recurring_rule(
    db: Session,
    rule_id: int,
    *,
    name: str | None = None,
    transaction_type: TransactionType | None = None,
    account_id: int | None = None,
    category_id: int | None = None,
    amount: Decimal | None = None,
    frequency: RecurringFrequency | None = None,
    day_of_month: int | None = None,
    weekday: int | None = None,
    nth_weekday: int | None = None,
    start_on: date | None = None,
    is_active: bool | None = None,
    auto_process_as_of: date | None = None,
) -> RecurringRuleView:
    """Update a Recurring Rule and recompute schedule cleanly."""
    rule = db.get(RecurringRule, rule_id)
    if rule is None:
        raise NotFoundError(f"找不到定期收支規則（ID: {rule_id}）。")

    target_name = _normalize_name(name) if name is not None else rule.name
    target_type = (
        transaction_type if transaction_type is not None else TransactionType(rule.transaction_type)
    )
    target_account_id = account_id if account_id is not None else rule.account_id
    target_category_id = category_id if category_id is not None else rule.category_id
    target_amount = amount if amount is not None else rule.amount
    target_freq = frequency if frequency is not None else RecurringFrequency(rule.frequency)
    target_dom = day_of_month if day_of_month is not None else rule.day_of_month
    target_wd = weekday if weekday is not None else rule.weekday
    target_nth = nth_weekday if nth_weekday is not None else rule.nth_weekday
    target_start = start_on if start_on is not None else rule.start_on

    account, _, q_amount = _validate_rule_refs(
        db,
        tx_type=target_type,
        account_id=target_account_id,
        category_id=target_category_id,
        amount=target_amount,
        check_account_active=(target_account_id != rule.account_id),
        check_category_active=(target_category_id != rule.category_id),
    )
    norm_dom, norm_wd, norm_nth = validate_schedule_params(
        target_freq,
        day_of_month=target_dom,
        weekday=target_wd,
        nth_weekday=target_nth,
    )

    schedule_changed = any(
        val is not None for val in (frequency, day_of_month, weekday, nth_weekday, start_on)
    )
    rule.name = target_name
    rule.transaction_type = target_type.value
    rule.account_id = account.id
    rule.currency = account.currency
    rule.category_id = target_category_id
    rule.amount = q_amount
    rule.frequency = target_freq.value
    rule.day_of_month = norm_dom
    rule.weekday = norm_wd
    rule.nth_weekday = norm_nth
    rule.start_on = target_start
    if schedule_changed:
        rule.next_run_on = first_occurrence_on_or_after(
            target_freq,
            target_start,
            day_of_month=norm_dom,
            weekday=norm_wd,
            nth_weekday=norm_nth,
        )
    if is_active is not None:
        rule.is_active = is_active

    db.commit()
    db.refresh(rule)

    if rule.is_active and schedule_changed:
        process_due_recurring_rules(db, as_of=auto_process_as_of)
        db.refresh(rule)

    return _hydrate_views(db, [rule])[0]


def toggle_recurring_rule(
    db: Session,
    rule_id: int,
    *,
    is_active: bool,
) -> RecurringRuleView:
    """Pause or resume a Recurring Rule without affecting past transactions."""
    return update_recurring_rule(db, rule_id, is_active=is_active)


def delete_recurring_rule(db: Session, rule_id: int) -> None:
    """Delete a Recurring Rule; past generated transactions remain in history."""
    rule = db.get(RecurringRule, rule_id)
    if rule is None:
        raise NotFoundError(f"找不到定期收支規則（ID: {rule_id}）。")
    db.delete(rule)
    db.commit()
