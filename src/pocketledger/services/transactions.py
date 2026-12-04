"""Application service layer for personal Transaction CRUD and filtering."""

from dataclasses import dataclass
from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from pocketledger.db.models import Account, Category, GroupExpense, Transaction, TransactionType
from pocketledger.domain.errors import NotFoundError, ValidationError
from pocketledger.domain.fx import convert_amount, normalize_currency, quantize_rate
from pocketledger.domain.money import ZERO, quantize_money
from pocketledger.domain.overview import month_date_range, parse_month_param
from pocketledger.services import fx as fx_service


@dataclass(frozen=True, slots=True)
class TransactionView:
    """Transaction details enriched with Account and Category display names."""

    id: int
    transaction_type: TransactionType
    account_id: int
    account_name: str
    to_account_id: int | None
    to_account_name: str | None
    to_currency: str | None
    category_id: int | None
    category_name: str | None
    amount: Decimal
    currency: str
    fx_rate: Decimal
    base_amount: Decimal
    to_amount: Decimal | None
    occurred_on: date
    note: str
    source_group_expense_id: int | None
    source_group_id: int | None
    recurring_rule_id: int | None
    receipt_fingerprint: str | None
    created_at: datetime
    updated_at: datetime


def _normalize_note(note: str) -> str:
    cleaned = note.strip()
    if len(cleaned) > 200:
        raise ValidationError("備註不可超過 200 個字元。")
    return cleaned


def _get_account_or_raise(db: Session, account_id: int, label: str = "帳戶") -> Account:
    account = db.get(Account, account_id)
    if account is None:
        raise NotFoundError(f"找不到{label}（ID: {account_id}）。")
    return account


def _get_category_or_raise(db: Session, category_id: int) -> Category:
    category = db.get(Category, category_id)
    if category is None:
        raise NotFoundError(f"找不到分類（ID: {category_id}）。")
    return category


def _validate_and_resolve(
    db: Session,
    *,
    tx_type: TransactionType,
    account_id: int,
    to_account_id: int | None,
    category_id: int | None,
    amount: Decimal,
    check_account_active: bool,
    check_to_account_active: bool,
    check_category_active: bool,
) -> tuple[Account, Account | None, Category | None, Decimal]:
    q_amount = quantize_money(amount)
    if q_amount <= ZERO:
        raise ValidationError("金額必須大於 0。")

    account = _get_account_or_raise(db, account_id, "帳戶")
    if check_account_active and account.is_archived:
        raise ValidationError("已封存的帳戶無法新增或轉入此交易。")

    to_account: Account | None = None
    category: Category | None = None

    if tx_type == TransactionType.TRANSFER:
        if to_account_id is None:
            raise ValidationError("轉帳必須指定轉入帳戶。")
        if to_account_id == account_id:
            raise ValidationError("轉帳的轉出與轉入帳戶不可相同。")
        if category_id is not None:
            raise ValidationError("轉帳不需指定分類。")
        to_account = _get_account_or_raise(db, to_account_id, "轉入帳戶")
        if check_to_account_active and to_account.is_archived:
            raise ValidationError("已封存的轉入帳戶無法接收轉帳。")
    else:
        if to_account_id is not None:
            raise ValidationError("只有轉帳才需要指定轉入帳戶。")
        if category_id is None:
            raise ValidationError("支出或收入交易必須指定分類。")
        category = _get_category_or_raise(db, category_id)
        if check_category_active and category.is_archived:
            raise ValidationError("已封存的分類無法用於此交易。")
        if category.category_type != tx_type.value:
            raise ValidationError("分類類型與交易類型不相符。")

    return account, to_account, category, q_amount


def _to_view(
    tx: Transaction,
    account_meta: dict[int, tuple[str, str]],
    category_names: dict[int, str],
    group_ids_by_expense: dict[int, int],
) -> TransactionView:
    src_name, _ = account_meta.get(tx.account_id, ("", tx.currency))
    to_name: str | None = None
    to_currency: str | None = None
    if tx.to_account_id is not None:
        to_name, to_currency = account_meta.get(tx.to_account_id, ("", tx.currency))

    base_amt = quantize_money(tx.base_amount) if tx.base_amount is not None else tx.amount
    return TransactionView(
        id=tx.id,
        transaction_type=TransactionType(tx.transaction_type),
        account_id=tx.account_id,
        account_name=src_name,
        to_account_id=tx.to_account_id,
        to_account_name=to_name,
        to_currency=to_currency,
        category_id=tx.category_id,
        category_name=(
            category_names.get(tx.category_id, "") if tx.category_id is not None else None
        ),
        amount=tx.amount,
        currency=tx.currency,
        fx_rate=quantize_rate(tx.fx_rate),
        base_amount=base_amt,
        to_amount=quantize_money(tx.to_amount) if tx.to_amount is not None else None,
        occurred_on=tx.occurred_on,
        note=tx.note,
        source_group_expense_id=tx.source_group_expense_id,
        source_group_id=(
            group_ids_by_expense.get(tx.source_group_expense_id)
            if tx.source_group_expense_id is not None
            else None
        ),
        recurring_rule_id=tx.recurring_rule_id,
        receipt_fingerprint=tx.receipt_fingerprint,
        created_at=tx.created_at,
        updated_at=tx.updated_at,
    )


def _hydrate_views(db: Session, rows: list[Transaction]) -> list[TransactionView]:
    if not rows:
        return []
    account_ids: set[int] = set()
    category_ids: set[int] = set()
    expense_ids: set[int] = set()
    for row in rows:
        account_ids.add(row.account_id)
        if row.to_account_id is not None:
            account_ids.add(row.to_account_id)
        if row.category_id is not None:
            category_ids.add(row.category_id)
        if row.source_group_expense_id is not None:
            expense_ids.add(row.source_group_expense_id)

    account_meta: dict[int, tuple[str, str]] = {
        int(aid): (str(name), str(cur))
        for aid, name, cur in db.execute(
            select(Account.id, Account.name, Account.currency).where(Account.id.in_(account_ids))
        ).all()
    }
    category_names: dict[int, str] = {}
    if category_ids:
        category_names = dict(
            db.execute(
                select(Category.id, Category.name).where(Category.id.in_(category_ids))
            ).all()
        )
    group_ids_by_expense: dict[int, int] = {}
    if expense_ids:
        group_ids_by_expense = dict(
            db.execute(
                select(GroupExpense.id, GroupExpense.group_id).where(
                    GroupExpense.id.in_(expense_ids)
                )
            ).all()
        )
    return [_to_view(row, account_meta, category_names, group_ids_by_expense) for row in rows]


def list_transactions(
    db: Session,
    *,
    month: str | None = None,
    transaction_type: TransactionType | None = None,
    category_id: int | None = None,
    account_id: int | None = None,
    limit: int | None = None,
) -> list[TransactionView]:
    """List Transactions ordered newest-first with optional month and entity filters."""
    stmt = select(Transaction).order_by(Transaction.occurred_on.desc(), Transaction.id.desc())

    if month is not None and month.strip():
        year, month_num = parse_month_param(month)
        start_date, end_date = month_date_range(year, month_num)
        stmt = stmt.where(
            Transaction.occurred_on >= start_date,
            Transaction.occurred_on <= end_date,
        )

    if transaction_type is not None:
        stmt = stmt.where(Transaction.transaction_type == transaction_type.value)

    if category_id is not None:
        stmt = stmt.where(Transaction.category_id == category_id)

    if account_id is not None:
        stmt = stmt.where(
            or_(
                Transaction.account_id == account_id,
                Transaction.to_account_id == account_id,
            )
        )

    if limit is not None:
        stmt = stmt.limit(limit)

    rows = list(db.execute(stmt).scalars().all())
    return _hydrate_views(db, rows)


def get_transaction(db: Session, transaction_id: int) -> TransactionView:
    """Fetch a single Transaction by ID."""
    tx = db.get(Transaction, transaction_id)
    if tx is None:
        raise NotFoundError(f"找不到交易紀錄（ID: {transaction_id}）。")
    return _hydrate_views(db, [tx])[0]


def _resolve_tx_fx(
    db: Session,
    *,
    tx_type: TransactionType,
    account: Account,
    to_account: Account | None,
    amount: Decimal,
    tx_date: date,
    base_currency: str,
    explicit_to_amount: Decimal | None,
    fallback_existing_to_amount: Decimal | None = None,
) -> tuple[Decimal, Decimal, Decimal | None]:
    if tx_type != TransactionType.TRANSFER and explicit_to_amount is not None:
        raise ValidationError("只有轉帳交易才可指定轉入金額。")

    norm_base = normalize_currency(base_currency)
    fx_rate = fx_service.resolve_rate(
        db,
        from_currency=account.currency,
        to_currency=norm_base,
        as_of_date=tx_date,
    )
    base_amount = convert_amount(amount, fx_rate)

    to_amount: Decimal | None = None
    if tx_type == TransactionType.TRANSFER and to_account is not None:
        if account.currency == to_account.currency:
            if explicit_to_amount is not None and quantize_money(explicit_to_amount) != amount:
                raise ValidationError("同幣別轉帳的轉出與轉入金額必須相同。")
            to_amount = None
        elif explicit_to_amount is not None:
            q_to = quantize_money(explicit_to_amount)
            if q_to <= ZERO:
                raise ValidationError("轉入金額必須大於 0。")
            to_amount = q_to
        elif fallback_existing_to_amount is not None:
            to_amount = fallback_existing_to_amount
        else:
            cross_rate = fx_service.resolve_rate(
                db,
                from_currency=account.currency,
                to_currency=to_account.currency,
                as_of_date=tx_date,
            )
            to_amount = convert_amount(amount, cross_rate)

    return fx_rate, base_amount, to_amount


def create_transaction(
    db: Session,
    *,
    transaction_type: TransactionType,
    account_id: int,
    amount: Decimal,
    to_account_id: int | None = None,
    to_amount: Decimal | None = None,
    category_id: int | None = None,
    occurred_on: date | None = None,
    note: str = "",
    receipt_fingerprint: str | None = None,
    base_currency: str = "HKD",
) -> TransactionView:
    """Create a validated Expense, Income, or Transfer Transaction with frozen FX snapshot."""
    account, to_account, _, q_amount = _validate_and_resolve(
        db,
        tx_type=transaction_type,
        account_id=account_id,
        to_account_id=to_account_id,
        category_id=category_id,
        amount=amount,
        check_account_active=True,
        check_to_account_active=True,
        check_category_active=True,
    )
    cleaned_note = _normalize_note(note)
    tx_date = occurred_on or date.today()
    fx_rate, base_amount, resolved_to_amount = _resolve_tx_fx(
        db,
        tx_type=transaction_type,
        account=account,
        to_account=to_account,
        amount=q_amount,
        tx_date=tx_date,
        base_currency=base_currency,
        explicit_to_amount=to_amount,
    )

    tx = Transaction(
        transaction_type=transaction_type.value,
        account_id=account.id,
        to_account_id=to_account_id,
        category_id=category_id,
        amount=q_amount,
        currency=account.currency,
        fx_rate=fx_rate,
        base_amount=base_amount,
        to_amount=resolved_to_amount,
        occurred_on=tx_date,
        note=cleaned_note,
        receipt_fingerprint=receipt_fingerprint,
    )
    db.add(tx)
    db.commit()
    db.refresh(tx)
    return _hydrate_views(db, [tx])[0]


def update_transaction(
    db: Session,
    transaction_id: int,
    *,
    transaction_type: TransactionType | None = None,
    account_id: int | None = None,
    to_account_id: int | None = None,
    to_amount: Decimal | None = None,
    category_id: int | None = None,
    amount: Decimal | None = None,
    occurred_on: date | None = None,
    note: str | None = None,
    base_currency: str = "HKD",
) -> TransactionView:
    """Update an existing Transaction while preserving type, FX snapshot, and invariants."""
    tx = db.get(Transaction, transaction_id)
    if tx is None:
        raise NotFoundError(f"找不到交易紀錄（ID: {transaction_id}）。")
    if tx.source_group_expense_id is not None:
        raise ValidationError("此筆支出與群組分帳連動，請前往對應分帳群組進行編輯或刪除。")

    target_type = (
        transaction_type if transaction_type is not None else TransactionType(tx.transaction_type)
    )
    target_account_id = account_id if account_id is not None else tx.account_id

    if target_type == TransactionType.TRANSFER:
        target_to_account_id = to_account_id if to_account_id is not None else tx.to_account_id
        target_category_id = category_id
    else:
        target_to_account_id = to_account_id
        target_category_id = category_id if category_id is not None else tx.category_id

    target_amount = amount if amount is not None else tx.amount
    target_date = occurred_on if occurred_on is not None else tx.occurred_on

    account, to_account, _, q_amount = _validate_and_resolve(
        db,
        tx_type=target_type,
        account_id=target_account_id,
        to_account_id=target_to_account_id,
        category_id=target_category_id,
        amount=target_amount,
        check_account_active=(target_account_id != tx.account_id),
        check_to_account_active=(
            target_to_account_id is not None and target_to_account_id != tx.to_account_id
        ),
        check_category_active=(
            target_category_id is not None and target_category_id != tx.category_id
        ),
    )

    same_transfer_inputs = (
        target_type == TransactionType.TRANSFER
        and tx.transaction_type == TransactionType.TRANSFER.value
        and tx.amount == q_amount
        and tx.account_id == account.id
        and tx.to_account_id == target_to_account_id
        and tx.occurred_on == target_date
    )
    fx_rate, base_amount, resolved_to_amount = _resolve_tx_fx(
        db,
        tx_type=target_type,
        account=account,
        to_account=to_account,
        amount=q_amount,
        tx_date=target_date,
        base_currency=base_currency,
        explicit_to_amount=to_amount,
        fallback_existing_to_amount=(tx.to_amount if same_transfer_inputs else None),
    )

    tx.transaction_type = target_type.value
    tx.account_id = account.id
    tx.currency = account.currency
    tx.to_account_id = target_to_account_id
    tx.category_id = target_category_id
    tx.amount = q_amount
    tx.fx_rate = fx_rate
    tx.base_amount = base_amount
    tx.to_amount = resolved_to_amount
    tx.occurred_on = target_date
    if note is not None:
        tx.note = _normalize_note(note)

    db.commit()
    db.refresh(tx)
    return _hydrate_views(db, [tx])[0]


def delete_transaction(db: Session, transaction_id: int) -> None:
    """Delete a Transaction by ID."""
    tx = db.get(Transaction, transaction_id)
    if tx is None:
        raise NotFoundError(f"找不到交易紀錄（ID: {transaction_id}）。")
    if tx.source_group_expense_id is not None:
        raise ValidationError("此筆支出與群組分帳連動，請前往對應分帳群組進行編輯或刪除。")
    db.delete(tx)
    db.commit()
