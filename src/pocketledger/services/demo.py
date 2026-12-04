"""Synthetic Traditional Chinese Hong Kong demo dataset loader and reset service."""

from dataclasses import dataclass
from datetime import date
from decimal import Decimal

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from pocketledger.db.models import (
    Account,
    AccountType,
    Category,
    CategoryType,
    ExchangeRate,
    ExpenseSplit,
    GroupExpense,
    GroupMember,
    MerchantCategoryRule,
    RecurringFrequency,
    RecurringRule,
    RoundingMode,
    SettlementRecord,
    SplitGroup,
    SplitMode,
    Transaction,
    TransactionType,
)
from pocketledger.domain.overview import format_month_key
from pocketledger.domain.splitting import SplitInput
from pocketledger.services import accounts as account_service
from pocketledger.services import budget as budget_service
from pocketledger.services import fx as fx_service
from pocketledger.services import groups as group_service
from pocketledger.services import receipt_rules as receipt_rule_service
from pocketledger.services import recurring as recurring_service
from pocketledger.services import settlements as settlement_service
from pocketledger.services import transactions as tx_service
from pocketledger.services.categories import seed_default_categories


@dataclass(frozen=True, slots=True)
class DemoResetSummary:
    """Counts and metadata describing a freshly seeded Demo dataset."""

    accounts_created: int
    transactions_created: int
    groups_created: int
    group_expenses_created: int
    settlements_created: int
    currency: str
    month: str


@dataclass(frozen=True, slots=True)
class ClearResetSummary:
    """Counts describing a clean reset back to factory-default categories."""

    categories_seeded: int


def _month_day(today: date, day: int) -> date:
    """Return a date inside today's month capped at today so entries remain visible."""
    return date(today.year, today.month, min(day, today.day))


def _clear_all_ledger_data(db: Session) -> None:
    """Delete all ledger data in foreign-key safe order."""
    db.execute(delete(Transaction))
    db.execute(delete(RecurringRule))
    db.execute(delete(MerchantCategoryRule))
    db.execute(delete(ExchangeRate))
    db.execute(delete(SettlementRecord))
    db.execute(delete(ExpenseSplit))
    db.execute(delete(GroupExpense))
    db.execute(delete(GroupMember))
    db.execute(delete(SplitGroup))
    db.execute(delete(Account))
    db.execute(delete(Category))
    budget_service.clear_monthly_budget(db)


def _category_id_map(db: Session) -> dict[tuple[str, str], int]:
    rows = db.execute(select(Category.category_type, Category.name, Category.id)).all()
    return {(str(cat_type), str(name)): int(cat_id) for cat_type, name, cat_id in rows}


def clear_all_data_to_default(db: Session) -> ClearResetSummary:
    """Erase all local ledger records and re-seed factory-default Categories cleanly."""
    _clear_all_ledger_data(db)
    seeded = seed_default_categories(db)
    receipt_rule_service.seed_default_merchant_rules(db)
    fx_service.seed_default_exchange_rates(db)
    return ClearResetSummary(categories_seeded=seeded)


def reset_and_load_demo_data(
    db: Session,
    *,
    currency: str = "HKD",
    reference_date: date | None = None,
) -> DemoResetSummary:
    """Replace existing local data with synthetic Hong Kong Traditional Chinese demo records."""
    today = reference_date or date.today()
    month_key = format_month_key(today.year, today.month)
    cleaned_currency = currency.strip().upper() or "HKD"

    _clear_all_ledger_data(db)
    seed_default_categories(db)
    receipt_rule_service.seed_default_merchant_rules(db)
    fx_service.seed_default_exchange_rates(db, base_currency=cleaned_currency)
    cat_map = _category_id_map(db)

    cash = account_service.create_account(
        db,
        name="現金錢包",
        account_type=AccountType.CASH,
        initial_balance=Decimal("1200.00"),
        currency=cleaned_currency,
        is_default=True,
    )
    bank = account_service.create_account(
        db,
        name="恆生銀行",
        account_type=AccountType.BANK,
        initial_balance=Decimal("28500.00"),
        currency=cleaned_currency,
    )
    ewallet = account_service.create_account(
        db,
        name="PayMe 電子錢包",
        account_type=AccountType.EWALLET,
        initial_balance=Decimal("1600.00"),
        currency=cleaned_currency,
    )
    credit = account_service.create_account(
        db,
        name="滙豐信用卡",
        account_type=AccountType.CREDIT_CARD,
        initial_balance=Decimal("0.00"),
        currency=cleaned_currency,
    )

    salary_cat_id = cat_map[(CategoryType.INCOME.value, "薪資")]
    food_cat_id = cat_map[(CategoryType.EXPENSE.value, "餐飲")]
    transport_cat_id = cat_map[(CategoryType.EXPENSE.value, "交通")]
    daily_cat_id = cat_map[(CategoryType.EXPENSE.value, "日用")]
    fun_cat_id = cat_map[(CategoryType.EXPENSE.value, "娛樂")]

    # Personal Income, Expenses, and Credit Card Payoff Transfer
    tx_service.create_transaction(
        db,
        transaction_type=TransactionType.INCOME,
        account_id=bank.id,
        category_id=salary_cat_id,
        amount=Decimal("26500.00"),
        occurred_on=_month_day(today, 1),
        note="月薪入帳",
    )
    tx_service.create_transaction(
        db,
        transaction_type=TransactionType.EXPENSE,
        account_id=cash.id,
        category_id=food_cat_id,
        amount=Decimal("68.00"),
        occurred_on=_month_day(today, 3),
        note="茶餐廳午餐",
    )
    tx_service.create_transaction(
        db,
        transaction_type=TransactionType.EXPENSE,
        account_id=ewallet.id,
        category_id=transport_cat_id,
        amount=Decimal("420.00"),
        occurred_on=_month_day(today, 4),
        note="港鐵月票儲值",
    )
    tx_service.create_transaction(
        db,
        transaction_type=TransactionType.EXPENSE,
        account_id=credit.id,
        category_id=daily_cat_id,
        amount=Decimal("235.50"),
        occurred_on=_month_day(today, 6),
        note="超市日用品",
    )
    tx_service.create_transaction(
        db,
        transaction_type=TransactionType.EXPENSE,
        account_id=credit.id,
        category_id=fun_cat_id,
        amount=Decimal("190.00"),
        occurred_on=_month_day(today, 8),
        note="週末電影票",
    )
    tx_service.create_transaction(
        db,
        transaction_type=TransactionType.EXPENSE,
        account_id=cash.id,
        category_id=food_cat_id,
        amount=Decimal("54.00"),
        occurred_on=_month_day(today, 10),
        note="咖啡與麵包",
    )
    tx_service.create_transaction(
        db,
        transaction_type=TransactionType.TRANSFER,
        account_id=bank.id,
        to_account_id=credit.id,
        amount=Decimal("425.50"),
        occurred_on=_month_day(today, 11),
        note="銀行轉帳清繳信用卡",
    )

    # Split Group with Synced Personal Shares and a partial Settlement Record
    group = group_service.create_group(
        db,
        name="西貢週末聚餐",
        self_name="我",
        member_names=["阿明", "嘉欣"],
        currency=cleaned_currency,
    )
    members_by_name = {m.name: m.id for m in group.members}
    self_id = members_by_name["我"]
    ming_id = members_by_name["阿明"]
    kayan_id = members_by_name["嘉欣"]

    group_service.create_group_expense(
        db,
        group.id,
        payer_member_id=self_id,
        description="海鮮晚餐",
        total_amount=Decimal("900.00"),
        split_mode=SplitMode.EQUAL,
        rounding_mode=RoundingMode.INTEGER,
        splits=[
            SplitInput(member_id=self_id),
            SplitInput(member_id=ming_id),
            SplitInput(member_id=kayan_id),
        ],
        occurred_on=_month_day(today, 12),
        sync_personal_share=True,
        personal_account_id=bank.id,
        personal_category_id=food_cat_id,
    )
    group_service.create_group_expense(
        db,
        group.id,
        payer_member_id=ming_id,
        description="的士車資",
        total_amount=Decimal("180.00"),
        split_mode=SplitMode.EQUAL,
        rounding_mode=RoundingMode.INTEGER,
        splits=[
            SplitInput(member_id=self_id),
            SplitInput(member_id=ming_id),
            SplitInput(member_id=kayan_id),
        ],
        occurred_on=_month_day(today, 12),
        sync_personal_share=True,
        personal_account_id=cash.id,
        personal_category_id=transport_cat_id,
    )
    group_service.create_group_expense(
        db,
        group.id,
        payer_member_id=kayan_id,
        description="飲品與甜品",
        total_amount=Decimal("240.00"),
        split_mode=SplitMode.SHARES,
        rounding_mode=RoundingMode.INTEGER,
        splits=[
            SplitInput(member_id=self_id, shares=Decimal("1")),
            SplitInput(member_id=ming_id, shares=Decimal("1")),
            SplitInput(member_id=kayan_id, shares=Decimal("2")),
        ],
        occurred_on=_month_day(today, 13),
        sync_personal_share=False,
    )

    settlement_service.create_settlement_record(
        db,
        group.id,
        from_member_id=ming_id,
        to_member_id=self_id,
        amount=Decimal("150.00"),
        settled_on=today,
        note="PayMe 先還部分款項",
    )

    next_month_year = today.year + 1 if today.month == 12 else today.year
    next_month_num = 1 if today.month == 12 else today.month + 1
    recurring_service.create_recurring_rule(
        db,
        name="每月發薪",
        transaction_type=TransactionType.INCOME,
        account_id=bank.id,
        category_id=salary_cat_id,
        amount=Decimal("26500.00"),
        frequency=RecurringFrequency.MONTHLY_NTH_WEEKDAY,
        weekday=0,
        nth_weekday=1,
        start_on=date(next_month_year, next_month_num, 1),
    )
    budget_service.set_monthly_budget(db, Decimal("8000.00"))

    return DemoResetSummary(
        accounts_created=4,
        transactions_created=9,
        groups_created=1,
        group_expenses_created=3,
        settlements_created=1,
        currency=cleaned_currency,
        month=month_key,
    )
