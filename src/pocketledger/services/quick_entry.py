"""Application service layer for Quick Entry parsing and transaction creation."""

from dataclasses import dataclass
from datetime import date
from decimal import Decimal

from sqlalchemy import select
from sqlalchemy.orm import Session

from pocketledger.db.models import Account, Category, CategoryType, TransactionType
from pocketledger.domain.errors import ValidationError
from pocketledger.domain.quick_entry import ParsedQuickEntry, parse_quick_entry_text
from pocketledger.services import transactions as tx_service
from pocketledger.services.transactions import TransactionView


@dataclass(frozen=True, slots=True)
class QuickEntryPreview:
    """Resolved preview of a Quick Entry string before saving."""

    transaction_type: TransactionType
    amount: Decimal
    currency: str
    note: str
    category_name: str
    category_id: int | None
    category_will_be_created: bool
    account_id: int
    account_name: str


def _resolve_account(db: Session, account_name: str | None) -> Account:
    if account_name is not None:
        account = db.execute(
            select(Account).where(Account.name == account_name)
        ).scalar_one_or_none()
        if account is None:
            raise ValidationError(f"找不到帳戶「{account_name}」。")
        if account.is_archived:
            raise ValidationError(f"帳戶「{account_name}」已封存，無法記帳。")
        return account

    default_account = db.execute(
        select(Account)
        .where(Account.is_archived.is_(False), Account.is_default.is_(True))
        .order_by(Account.id.asc())
    ).scalar_one_or_none()
    if default_account is not None:
        return default_account

    first_active = (
        db.execute(select(Account).where(Account.is_archived.is_(False)).order_by(Account.id.asc()))
        .scalars()
        .first()
    )
    if first_active is None:
        raise ValidationError("尚未建立可用帳戶，請先前往「帳戶」新增至少一個帳戶。")
    return first_active


def _resolve_category(
    db: Session,
    category_name: str | None,
    tx_type: TransactionType,
) -> tuple[Category | None, str, bool]:
    target_name = category_name or "其他"
    if len(target_name) > 60:
        raise ValidationError("分類名稱不可超過 60 個字元。")

    existing = db.execute(
        select(Category).where(
            Category.category_type == tx_type.value,
            Category.name == target_name,
        )
    ).scalar_one_or_none()
    if existing is not None:
        if existing.is_archived:
            raise ValidationError(f"分類「{target_name}」已封存，請先恢復或改用其他分類。")
        return existing, existing.name, False

    return None, target_name, True


def _parse_and_resolve(
    db: Session,
    raw_text: str,
) -> tuple[ParsedQuickEntry, Account, Category | None, str, bool]:
    parsed = parse_quick_entry_text(raw_text)
    account = _resolve_account(db, parsed.account_name)
    category, resolved_cat_name, will_create = _resolve_category(
        db, parsed.category_name, parsed.transaction_type
    )
    return parsed, account, category, resolved_cat_name, will_create


def preview_quick_entry(db: Session, raw_text: str) -> QuickEntryPreview:
    """Parse and resolve a Quick Entry string without mutating the database."""
    parsed, account, category, resolved_cat_name, will_create = _parse_and_resolve(db, raw_text)
    return QuickEntryPreview(
        transaction_type=parsed.transaction_type,
        amount=parsed.amount,
        currency=account.currency,
        note=parsed.note,
        category_name=resolved_cat_name,
        category_id=category.id if category is not None else None,
        category_will_be_created=will_create,
        account_id=account.id,
        account_name=account.name,
    )


def create_quick_entry(
    db: Session,
    raw_text: str,
    *,
    occurred_on: date | None = None,
) -> TransactionView:
    """Parse a Quick Entry string, auto-creating unknown #Category if needed, and save."""
    parsed, account, category, resolved_cat_name, _ = _parse_and_resolve(db, raw_text)
    try:
        if category is None:
            category = Category(
                name=resolved_cat_name,
                category_type=CategoryType(parsed.transaction_type.value).value,
                is_system=False,
                is_archived=False,
            )
            db.add(category)
            db.flush()

        return tx_service.create_transaction(
            db,
            transaction_type=parsed.transaction_type,
            account_id=account.id,
            category_id=category.id,
            amount=parsed.amount,
            occurred_on=occurred_on,
            note=parsed.note,
        )
    except Exception:
        db.rollback()
        raise
