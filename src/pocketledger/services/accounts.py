"""Application service layer for Account management and live balance computation."""

from dataclasses import dataclass
from datetime import datetime
from decimal import Decimal

from sqlalchemy import func, inspect, or_, select, update
from sqlalchemy.orm import Session

from pocketledger.db.models import Account, AccountType, Transaction, TransactionType
from pocketledger.domain.balances import calculate_account_balance
from pocketledger.domain.errors import (
    ConflictError,
    NotFoundError,
    ResourceInUseError,
    ValidationError,
)
from pocketledger.domain.fx import convert_amount, normalize_currency
from pocketledger.domain.money import ZERO, quantize_money
from pocketledger.services import fx as fx_service


@dataclass(frozen=True, slots=True)
class AccountSummary:
    """Account details enriched with live computed balance."""

    id: int
    name: str
    account_type: AccountType
    currency: str
    initial_balance: Decimal
    balance: Decimal
    is_default: bool
    is_archived: bool
    created_at: datetime
    updated_at: datetime


def _has_transactions_table(db: Session) -> bool:
    return inspect(db.get_bind()).has_table("transactions")


def _compute_flows_by_account(db: Session) -> dict[int, tuple[Decimal, Decimal]]:
    if not _has_transactions_table(db):
        return {}

    flows: dict[int, list[Decimal]] = {}

    def _add_flow(account_id: int, is_inflow: bool, amount: Decimal) -> None:
        bucket = flows.setdefault(account_id, [ZERO, ZERO])
        if is_inflow:
            bucket[0] += amount
        else:
            bucket[1] += amount

    rows = db.execute(
        select(
            Transaction.transaction_type,
            Transaction.account_id,
            Transaction.to_account_id,
            Transaction.amount,
            Transaction.to_amount,
        )
    ).all()
    for tx_type, account_id, to_account_id, raw_amount, raw_to_amount in rows:
        amount = quantize_money(raw_amount)
        if tx_type == TransactionType.INCOME.value:
            _add_flow(account_id, True, amount)
        elif tx_type == TransactionType.EXPENSE.value:
            _add_flow(account_id, False, amount)
        elif tx_type == TransactionType.TRANSFER.value:
            _add_flow(account_id, False, amount)
            if to_account_id is not None:
                credited = quantize_money(raw_to_amount) if raw_to_amount is not None else amount
                _add_flow(to_account_id, True, credited)

    return {aid: (vals[0], vals[1]) for aid, vals in flows.items()}


def convert_balance_to_base(
    db: Session,
    balance: Decimal,
    currency: str,
    base_currency: str,
) -> Decimal:
    """Convert an Account balance into Base Currency using the latest cached FX rate."""
    q_balance = quantize_money(balance)
    norm_cur = normalize_currency(currency)
    norm_base = normalize_currency(base_currency)
    if norm_cur == norm_base or q_balance == ZERO:
        return q_balance
    try:
        rate = fx_service.resolve_rate(db, from_currency=norm_cur, to_currency=norm_base)
    except NotFoundError:
        return q_balance
    return convert_amount(q_balance, rate)


def count_account_transactions(db: Session, account_id: int) -> int:
    """Return how many transactions reference this Account as source or destination."""
    if not _has_transactions_table(db):
        return 0
    result = db.execute(
        select(func.count())
        .select_from(Transaction)
        .where(
            or_(
                Transaction.account_id == account_id,
                Transaction.to_account_id == account_id,
            )
        )
    ).scalar_one()
    return int(result)


def _to_summary(account: Account, flows: dict[int, tuple[Decimal, Decimal]]) -> AccountSummary:
    inflows, outflows = flows.get(account.id, (ZERO, ZERO))
    balance = calculate_account_balance(
        initial_balance=account.initial_balance,
        inflows=inflows,
        outflows=outflows,
    )
    return AccountSummary(
        id=account.id,
        name=account.name,
        account_type=AccountType(account.account_type),
        currency=account.currency,
        initial_balance=account.initial_balance,
        balance=balance,
        is_default=account.is_default,
        is_archived=account.is_archived,
        created_at=account.created_at,
        updated_at=account.updated_at,
    )


def _get_account_row(db: Session, account_id: int) -> Account:
    account = db.get(Account, account_id)
    if account is None:
        raise NotFoundError(f"找不到帳戶（ID: {account_id}）。")
    return account


def _normalize_name(name: str) -> str:
    cleaned = name.strip()
    if not cleaned:
        raise ValidationError("帳戶名稱不可為空。")
    if len(cleaned) > 80:
        raise ValidationError("帳戶名稱不可超過 80 個字元。")
    return cleaned


def _normalize_currency(currency: str) -> str:
    cleaned = currency.strip().upper()
    if len(cleaned) != 3 or not cleaned.isalpha():
        raise ValidationError("幣別代碼必須為 3 碼英文字母（例如 HKD）。")
    return cleaned


def _clear_default_flags(db: Session, exclude_id: int | None = None) -> None:
    stmt = update(Account).values(is_default=False)
    if exclude_id is not None:
        stmt = stmt.where(Account.id != exclude_id)
    db.execute(stmt)


def _promote_first_active_account(db: Session, exclude_id: int | None = None) -> None:
    stmt = select(Account).where(Account.is_archived.is_(False)).order_by(Account.id.asc())
    if exclude_id is not None:
        stmt = stmt.where(Account.id != exclude_id)
    candidate = db.execute(stmt).scalars().first()
    if candidate is not None:
        candidate.is_default = True


def list_accounts(db: Session, *, include_archived: bool = False) -> list[AccountSummary]:
    """List Accounts ordered by default status, active status, and ID."""
    stmt = select(Account).order_by(
        Account.is_archived.asc(),
        Account.is_default.desc(),
        Account.id.asc(),
    )
    if not include_archived:
        stmt = stmt.where(Account.is_archived.is_(False))
    rows = db.execute(stmt).scalars().all()
    flows = _compute_flows_by_account(db)
    return [_to_summary(row, flows) for row in rows]


def get_account(db: Session, account_id: int) -> AccountSummary:
    """Fetch a single Account with its live computed balance."""
    account = _get_account_row(db, account_id)
    flows = _compute_flows_by_account(db)
    return _to_summary(account, flows)


def create_account(
    db: Session,
    *,
    name: str,
    account_type: AccountType,
    initial_balance: Decimal = ZERO,
    currency: str = "HKD",
    is_default: bool = False,
) -> AccountSummary:
    """Create a new Account with quantized Decimal initial balance."""
    cleaned_name = _normalize_name(name)
    cleaned_currency = _normalize_currency(currency)
    quantized_initial = quantize_money(initial_balance)

    existing = db.execute(select(Account).where(Account.name == cleaned_name)).scalar_one_or_none()
    if existing is not None:
        raise ConflictError(f"帳戶名稱「{cleaned_name}」已存在。")

    has_active_default = (
        db.execute(
            select(Account.id).where(
                Account.is_default.is_(True),
                Account.is_archived.is_(False),
            )
        ).first()
        is not None
    )
    effective_default = is_default or not has_active_default
    if effective_default:
        _clear_default_flags(db)

    account = Account(
        name=cleaned_name,
        account_type=account_type.value,
        currency=cleaned_currency,
        initial_balance=quantized_initial,
        is_default=effective_default,
        is_archived=False,
    )
    db.add(account)
    db.commit()
    db.refresh(account)
    flows = _compute_flows_by_account(db)
    return _to_summary(account, flows)


def update_account(
    db: Session,
    account_id: int,
    *,
    name: str | None = None,
    account_type: AccountType | None = None,
    initial_balance: Decimal | None = None,
    is_default: bool | None = None,
    is_archived: bool | None = None,
) -> AccountSummary:
    """Update an Account's attributes, default designation, or archive state."""
    account = _get_account_row(db, account_id)

    if name is not None:
        cleaned_name = _normalize_name(name)
        dup = db.execute(
            select(Account).where(Account.name == cleaned_name, Account.id != account_id)
        ).scalar_one_or_none()
        if dup is not None:
            raise ConflictError(f"帳戶名稱「{cleaned_name}」已存在。")
        account.name = cleaned_name

    if account_type is not None:
        account.account_type = account_type.value

    if initial_balance is not None:
        account.initial_balance = quantize_money(initial_balance)

    target_archived = account.is_archived if is_archived is None else is_archived
    if is_default is True and target_archived:
        raise ValidationError("已封存的帳戶無法設為預設帳戶。")

    if is_archived is not None:
        account.is_archived = is_archived
        if is_archived and account.is_default:
            account.is_default = False
            _promote_first_active_account(db, exclude_id=account.id)
        elif not is_archived:
            has_active_default = (
                db.execute(
                    select(Account.id).where(
                        Account.is_default.is_(True),
                        Account.is_archived.is_(False),
                    )
                ).first()
                is not None
            )
            if not has_active_default:
                account.is_default = True

    if is_default is True:
        _clear_default_flags(db, exclude_id=account.id)
        account.is_default = True
    elif is_default is False:
        account.is_default = False

    db.commit()
    db.refresh(account)
    flows = _compute_flows_by_account(db)
    return _to_summary(account, flows)


def archive_account(db: Session, account_id: int) -> AccountSummary:
    """Archive an Account while preserving its historical ledger references."""
    return update_account(db, account_id, is_archived=True)


def unarchive_account(db: Session, account_id: int) -> AccountSummary:
    """Restore an archived Account to active status."""
    return update_account(db, account_id, is_archived=False)


def delete_account(db: Session, account_id: int) -> None:
    """Hard-delete an unused Account; reject if referenced by any Transaction."""
    account = _get_account_row(db, account_id)
    if count_account_transactions(db, account_id) > 0:
        raise ResourceInUseError("此帳戶已有交易紀錄，無法刪除，請改用封存。")

    was_default = account.is_default
    db.delete(account)
    if was_default:
        db.flush()
        _promote_first_active_account(db)
    db.commit()
