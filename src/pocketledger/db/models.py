"""SQLAlchemy ORM models for PocketLedger."""

from datetime import UTC, date, datetime
from decimal import Decimal
from enum import StrEnum

from sqlalchemy import Boolean, Date, DateTime, ForeignKey, Integer, String, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from pocketledger.db.base import Base
from pocketledger.db.types import DecimalString, RateDecimalString
from pocketledger.domain.fx import ONE_RATE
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


class MerchantCategoryRule(Base):
    """Keyword-matching rule mapping a merchant or receipt term to an Expense Category."""

    __tablename__ = "merchant_category_rules"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    keyword: Mapped[str] = mapped_column(String(80), nullable=False, unique=True, index=True)
    category_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("categories.id", ondelete="CASCADE"), nullable=False, index=True
    )
    priority: Mapped[int] = mapped_column(Integer, nullable=False, default=100)
    is_system: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now, onupdate=_utc_now
    )


class SplitMode(StrEnum):
    """Supported Group Expense split distribution modes."""

    EQUAL = "equal"
    EXACT = "exact"
    SHARES = "shares"


SPLIT_MODE_LABELS: dict[SplitMode, str] = {
    SplitMode.EQUAL: "均分",
    SplitMode.EXACT: "指定金額",
    SplitMode.SHARES: "份數",
}


class RoundingMode(StrEnum):
    """Supported rounding modes for Equal and Shares splits."""

    INTEGER = "integer"
    EXACT_CENT = "exact_cent"


ROUNDING_MODE_LABELS: dict[RoundingMode, str] = {
    RoundingMode.INTEGER: "整數進位",
    RoundingMode.EXACT_CENT: "精確 0.01",
}


class SplitGroup(Base):
    """A named collection of people tracking shared expenses and balances."""

    __tablename__ = "split_groups"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(String(80), nullable=False)
    currency: Mapped[str] = mapped_column(String(3), nullable=False, default="HKD")
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now, onupdate=_utc_now
    )


class GroupMember(Base):
    """A lightweight named participant within a Split Group."""

    __tablename__ = "group_members"
    __table_args__ = (UniqueConstraint("group_id", "name", name="uq_group_members_group_name"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    group_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("split_groups.id", ondelete="CASCADE"), nullable=False, index=True
    )
    name: Mapped[str] = mapped_column(String(60), nullable=False)
    is_self: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now, onupdate=_utc_now
    )


class GroupExpense(Base):
    """A shared purchase recorded inside a Split Group."""

    __tablename__ = "group_expenses"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    group_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("split_groups.id", ondelete="CASCADE"), nullable=False, index=True
    )
    payer_member_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("group_members.id", ondelete="RESTRICT"), nullable=False, index=True
    )
    description: Mapped[str] = mapped_column(String(200), nullable=False)
    total_amount: Mapped[Decimal] = mapped_column(DecimalString(), nullable=False)
    currency: Mapped[str] = mapped_column(String(3), nullable=False, default="HKD")
    fx_rate: Mapped[Decimal] = mapped_column(
        RateDecimalString(),
        nullable=False,
        default=ONE_RATE,
        server_default="1.000000",
    )
    group_amount: Mapped[Decimal | None] = mapped_column(DecimalString(), nullable=True)
    split_mode: Mapped[str] = mapped_column(String(20), nullable=False)
    rounding_mode: Mapped[str] = mapped_column(
        String(20), nullable=False, default=RoundingMode.INTEGER.value
    )
    occurred_on: Mapped[date] = mapped_column(Date, nullable=False, index=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now, onupdate=_utc_now
    )


class ExpenseSplit(Base):
    """An individual Group Member's owed portion of a Group Expense."""

    __tablename__ = "expense_splits"
    __table_args__ = (
        UniqueConstraint("group_expense_id", "member_id", name="uq_expense_splits_expense_member"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    group_expense_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("group_expenses.id", ondelete="CASCADE"), nullable=False, index=True
    )
    member_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("group_members.id", ondelete="RESTRICT"), nullable=False, index=True
    )
    share_amount: Mapped[Decimal] = mapped_column(DecimalString(), nullable=False)
    share_weight: Mapped[Decimal | None] = mapped_column(DecimalString(), nullable=True)
    original_share_amount: Mapped[Decimal | None] = mapped_column(DecimalString(), nullable=True)


class SettlementRecord(Base):
    """A confirmed repayment logged between two Group Members."""

    __tablename__ = "settlement_records"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    group_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("split_groups.id", ondelete="CASCADE"), nullable=False, index=True
    )
    from_member_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("group_members.id", ondelete="RESTRICT"), nullable=False, index=True
    )
    to_member_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("group_members.id", ondelete="RESTRICT"), nullable=False, index=True
    )
    amount: Mapped[Decimal] = mapped_column(DecimalString(), nullable=False)
    currency: Mapped[str] = mapped_column(String(3), nullable=False, default="HKD")
    settled_on: Mapped[date] = mapped_column(Date, nullable=False, index=True)
    note: Mapped[str] = mapped_column(String(200), nullable=False, default="")
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now
    )


class RecurringFrequency(StrEnum):
    """Supported repeat cadences for Recurring Income and Expense rules."""

    MONTHLY_DAY = "monthly_day"
    MONTHLY_NTH_WEEKDAY = "monthly_nth_weekday"
    WEEKLY = "weekly"


RECURRING_FREQUENCY_LABELS: dict[RecurringFrequency, str] = {
    RecurringFrequency.MONTHLY_DAY: "每月固定幾號",
    RecurringFrequency.MONTHLY_NTH_WEEKDAY: "每月第幾個星期幾",
    RecurringFrequency.WEEKLY: "每週固定星期幾",
}


class RecurringRule(Base):
    """Rule defining an automatic recurring Income or Expense Transaction schedule."""

    __tablename__ = "recurring_rules"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(String(120), nullable=False)
    transaction_type: Mapped[str] = mapped_column(String(20), nullable=False, index=True)
    account_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("accounts.id", ondelete="CASCADE"), nullable=False, index=True
    )
    category_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("categories.id", ondelete="RESTRICT"), nullable=False, index=True
    )
    amount: Mapped[Decimal] = mapped_column(DecimalString(), nullable=False)
    currency: Mapped[str] = mapped_column(String(3), nullable=False, default="HKD")
    frequency: Mapped[str] = mapped_column(String(30), nullable=False)
    day_of_month: Mapped[int | None] = mapped_column(Integer, nullable=True)
    weekday: Mapped[int | None] = mapped_column(Integer, nullable=True)
    nth_weekday: Mapped[int | None] = mapped_column(Integer, nullable=True)
    start_on: Mapped[date] = mapped_column(Date, nullable=False)
    next_run_on: Mapped[date] = mapped_column(Date, nullable=False, index=True)
    is_active: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now, onupdate=_utc_now
    )


class ExchangeRate(Base):
    """Cached dated exchange rate snapshot (1 from_currency = rate to_currency)."""

    __tablename__ = "exchange_rates"
    __table_args__ = (
        UniqueConstraint(
            "from_currency",
            "to_currency",
            "as_of_date",
            name="uq_exchange_rates_pair_date",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    from_currency: Mapped[str] = mapped_column(String(3), nullable=False, index=True)
    to_currency: Mapped[str] = mapped_column(String(3), nullable=False, index=True)
    rate: Mapped[Decimal] = mapped_column(RateDecimalString(), nullable=False)
    as_of_date: Mapped[date] = mapped_column(Date, nullable=False, index=True)
    source: Mapped[str] = mapped_column(String(20), nullable=False, default="manual")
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
    __table_args__ = (
        UniqueConstraint(
            "recurring_rule_id",
            "occurred_on",
            name="uq_transactions_recurring_rule_date",
        ),
    )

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
    fx_rate: Mapped[Decimal] = mapped_column(RateDecimalString(), nullable=False, default=ONE_RATE)
    base_amount: Mapped[Decimal | None] = mapped_column(DecimalString(), nullable=True)
    to_amount: Mapped[Decimal | None] = mapped_column(DecimalString(), nullable=True)
    occurred_on: Mapped[date] = mapped_column(Date, nullable=False, index=True)
    note: Mapped[str] = mapped_column(String(200), nullable=False, default="")
    source_group_expense_id: Mapped[int | None] = mapped_column(
        Integer,
        ForeignKey("group_expenses.id", ondelete="CASCADE"),
        nullable=True,
        unique=True,
        index=True,
    )
    recurring_rule_id: Mapped[int | None] = mapped_column(
        Integer,
        ForeignKey("recurring_rules.id", ondelete="SET NULL"),
        nullable=True,
        index=True,
    )
    receipt_fingerprint: Mapped[str | None] = mapped_column(
        String(64),
        nullable=True,
        index=True,
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_utc_now, onupdate=_utc_now
    )
