"""SQLAlchemy ORM models for PocketLedger."""

from datetime import UTC, date, datetime
from decimal import Decimal
from enum import StrEnum

from sqlalchemy import Boolean, Date, DateTime, ForeignKey, Integer, String, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from pocketledger.db.base import Base
from pocketledger.db.types import DecimalString
from pocketledger.domain.money import ZERO


class AccountType(StrEnum):
    """Supported Account classifications."""

    CASH = "cash"
    BANK = "bank"
    EWALLET = "e_wallet"
    CREDIT_CARD = "credit_card"


ACCOUNT_TYPE_LABELS: dict[AccountType, str] = {
    AccountType.CASH: "現金",
    AccountType.BANK: "銀行",
    AccountType.EWALLET: "電子錢包",
    AccountType.CREDIT_CARD: "信用卡",
}


class CategoryType(StrEnum):
    """Supported Category classifications."""

    EXPENSE = "expense"
    INCOME = "income"


CATEGORY_TYPE_LABELS: dict[CategoryType, str] = {
    CategoryType.EXPENSE: "支出",
    CategoryType.INCOME: "收入",
}


def _utc_now() -> datetime:
    return datetime.now(UTC)


class Account(Base):
    """A store of money tracked by the owner."""

    __tablename__ = "accounts"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(String(80), nullable=False, unique=True)
    account_type: Mapped[str] = mapped_column(String(20), nullable=False)
    currency: Mapped[str] = mapped_column(String(3), nullable=False, default="HKD")
    initial_balance: Mapped[Decimal] = mapped_column(DecimalString(), nullable=False, default=ZERO)
    is_default: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    is_archived: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now, onupdate=_utc_now
    )


class Category(Base):
    """User-editable classification label assigned to an Expense or Income."""

    __tablename__ = "categories"
    __table_args__ = (UniqueConstraint("category_type", "name", name="uq_categories_type_name"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(String(60), nullable=False)
    category_type: Mapped[str] = mapped_column(String(20), nullable=False)
    is_system: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    is_archived: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now, onupdate=_utc_now
    )


class TransactionType(StrEnum):
    """Supported personal Transaction classifications."""

    EXPENSE = "expense"
    INCOME = "income"
    TRANSFER = "transfer"


TRANSACTION_TYPE_LABELS: dict[TransactionType, str] = {
    TransactionType.EXPENSE: "支出",
    TransactionType.INCOME: "收入",
    TransactionType.TRANSFER: "轉帳",
}


class Transaction(Base):
    """A recorded personal financial movement of type Expense, Income, or Transfer."""

    __tablename__ = "transactions"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    transaction_type: Mapped[str] = mapped_column(String(20), nullable=False, index=True)
    account_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("accounts.id", ondelete="RESTRICT"), nullable=False, index=True
    )
    to_account_id: Mapped[int | None] = mapped_column(
        Integer, ForeignKey("accounts.id", ondelete="RESTRICT"), nullable=True, index=True
    )
    category_id: Mapped[int | None] = mapped_column(
        Integer, ForeignKey("categories.id", ondelete="RESTRICT"), nullable=True, index=True
    )
    amount: Mapped[Decimal] = mapped_column(DecimalString(), nullable=False)
    currency: Mapped[str] = mapped_column(String(3), nullable=False, default="HKD")
    occurred_on: Mapped[date] = mapped_column(Date, nullable=False, index=True)
    note: Mapped[str] = mapped_column(String(200), nullable=False, default="")
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now, onupdate=_utc_now
    )
