"""Local JSON backup export and atomic in-memory restore service."""

from dataclasses import dataclass
from datetime import UTC, date, datetime
from decimal import Decimal

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from pocketledger.db.base import AppSetting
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
from pocketledger.domain.errors import ValidationError
from pocketledger.domain.fx import ONE_RATE, normalize_currency, quantize_rate
from pocketledger.domain.money import quantize_money
from pocketledger.services.budget import MONTHLY_BUDGET_KEY, get_monthly_budget

BACKUP_SCHEMA_VERSION = 1

_REQUIRED_KEYS = (
    "categories",
    "accounts",
    "split_groups",
    "group_members",
    "group_expenses",
    "expense_splits",
    "settlement_records",
    "transactions",
)


@dataclass(frozen=True, slots=True)
class BackupRestoreSummary:
    """Counts of entities restored atomically from a JSON backup."""

    categories_restored: int
    accounts_restored: int
    transactions_restored: int
    groups_restored: int
    group_expenses_restored: int
    settlements_restored: int
    recurring_rules_restored: int = 0
    merchant_rules_restored: int = 0
    exchange_rates_restored: int = 0


def _parse_strict_decimal(value: object, label: str) -> Decimal:
    if isinstance(value, float) or isinstance(value, bool):
        raise ValidationError(f"備份欄位「{label}」不可使用浮點數或布林值。")
    if not isinstance(value, str | int | Decimal):
        raise ValidationError(f"備份欄位「{label}」金額格式無效。")
    try:
        return quantize_money(value)
    except Exception as exc:
        raise ValidationError(f"備份欄位「{label}」金額無法解析。") from exc


def _parse_optional_decimal(value: object, label: str) -> Decimal | None:
    if value is None:
        return None
    return _parse_strict_decimal(value, label)


def _parse_strict_rate(value: object, label: str) -> Decimal:
    if isinstance(value, float) or isinstance(value, bool):
        raise ValidationError(f"備份欄位「{label}」不可使用浮點數或布林值。")
    if not isinstance(value, str | int | Decimal):
        raise ValidationError(f"備份欄位「{label}」匯率格式無效。")
    try:
        return quantize_rate(value)
    except Exception as exc:
        raise ValidationError(f"備份欄位「{label}」匯率無法解析。") from exc


def _parse_int(value: object, label: str) -> int:
    if isinstance(value, bool) or not isinstance(value, int):
        raise ValidationError(f"備份欄位「{label}」必須為整數 ID。")
    return value


def _parse_optional_int(value: object, label: str) -> int | None:
    if value is None:
        return None
    return _parse_int(value, label)


def _parse_bool(value: object, label: str) -> bool:
    if not isinstance(value, bool):
        raise ValidationError(f"備份欄位「{label}」必須為布林值。")
    return value


def _parse_str(value: object, label: str) -> str:
    if not isinstance(value, str):
        raise ValidationError(f"備份欄位「{label}」必須為文字。")
    return value


def _parse_date(value: object, label: str) -> date:
    raw = _parse_str(value, label)
    try:
        return date.fromisoformat(raw)
    except ValueError as exc:
        raise ValidationError(f"備份欄位「{label}」日期格式無效：{raw}。") from exc


def _as_dict_list(payload: dict[str, object], key: str) -> list[dict[str, object]]:
    raw = payload.get(key)
    if not isinstance(raw, list) or not all(isinstance(item, dict) for item in raw):
        raise ValidationError(f"備份檔案缺少有效陣列欄位「{key}」。")
    return raw


def export_backup_payload(db: Session, *, currency: str = "HKD") -> dict[str, object]:
    """Serialize all local ledger entities into a versioned JSON-compatible dictionary."""
    categories = db.execute(select(Category).order_by(Category.id.asc())).scalars().all()
    accounts = db.execute(select(Account).order_by(Account.id.asc())).scalars().all()
    groups = db.execute(select(SplitGroup).order_by(SplitGroup.id.asc())).scalars().all()
    members = db.execute(select(GroupMember).order_by(GroupMember.id.asc())).scalars().all()
    expenses = db.execute(select(GroupExpense).order_by(GroupExpense.id.asc())).scalars().all()
    splits = db.execute(select(ExpenseSplit).order_by(ExpenseSplit.id.asc())).scalars().all()
    settlements = (
        db.execute(select(SettlementRecord).order_by(SettlementRecord.id.asc())).scalars().all()
    )
    recurring_rules = (
        db.execute(select(RecurringRule).order_by(RecurringRule.id.asc())).scalars().all()
    )
    merchant_rules = (
        db.execute(select(MerchantCategoryRule).order_by(MerchantCategoryRule.id.asc()))
        .scalars()
        .all()
    )
    exchange_rates = (
        db.execute(select(ExchangeRate).order_by(ExchangeRate.id.asc())).scalars().all()
    )
    transactions = db.execute(select(Transaction).order_by(Transaction.id.asc())).scalars().all()
    monthly_budget = get_monthly_budget(db)

    return {
        "schema_version": BACKUP_SCHEMA_VERSION,
        "exported_at": datetime.now(UTC).isoformat(),
        "currency": currency.strip().upper() or "HKD",
        "monthly_budget": str(monthly_budget) if monthly_budget is not None else None,
        "categories": [
            {
                "id": c.id,
                "name": c.name,
                "category_type": c.category_type,
                "is_system": c.is_system,
                "is_archived": c.is_archived,
            }
            for c in categories
        ],
        "accounts": [
            {
                "id": a.id,
                "name": a.name,
                "account_type": a.account_type,
                "currency": a.currency,
                "initial_balance": str(quantize_money(a.initial_balance)),
                "is_default": a.is_default,
                "is_archived": a.is_archived,
            }
            for a in accounts
        ],
        "split_groups": [
            {
                "id": g.id,
                "name": g.name,
                "currency": g.currency,
            }
            for g in groups
        ],
        "group_members": [
            {
                "id": m.id,
                "group_id": m.group_id,
                "name": m.name,
                "is_self": m.is_self,
            }
            for m in members
        ],
        "group_expenses": [
            {
                "id": e.id,
                "group_id": e.group_id,
                "payer_member_id": e.payer_member_id,
                "description": e.description,
                "total_amount": str(quantize_money(e.total_amount)),
                "currency": e.currency,
                "fx_rate": str(quantize_rate(e.fx_rate)),
                "group_amount": str(
                    quantize_money(e.group_amount if e.group_amount is not None else e.total_amount)
                ),
                "split_mode": e.split_mode,
                "rounding_mode": e.rounding_mode,
                "occurred_on": e.occurred_on.isoformat(),
            }
            for e in expenses
        ],
        "expense_splits": [
            {
                "group_expense_id": s.group_expense_id,
                "member_id": s.member_id,
                "share_amount": str(quantize_money(s.share_amount)),
                "share_weight": (
                    str(quantize_money(s.share_weight)) if s.share_weight is not None else None
                ),
                "original_share_amount": (
                    str(quantize_money(s.original_share_amount))
                    if s.original_share_amount is not None
                    else None
                ),
            }
            for s in splits
        ],
        "settlement_records": [
            {
                "group_id": r.group_id,
                "from_member_id": r.from_member_id,
                "to_member_id": r.to_member_id,
                "amount": str(quantize_money(r.amount)),
                "currency": r.currency,
                "settled_on": r.settled_on.isoformat(),
                "note": r.note,
            }
            for r in settlements
        ],
        "recurring_rules": [
            {
                "id": rr.id,
                "name": rr.name,
                "transaction_type": rr.transaction_type,
                "account_id": rr.account_id,
                "category_id": rr.category_id,
                "amount": str(quantize_money(rr.amount)),
                "currency": rr.currency,
                "frequency": rr.frequency,
                "day_of_month": rr.day_of_month,
                "weekday": rr.weekday,
                "nth_weekday": rr.nth_weekday,
                "start_on": rr.start_on.isoformat(),
                "next_run_on": rr.next_run_on.isoformat(),
                "is_active": rr.is_active,
            }
            for rr in recurring_rules
        ],
        "merchant_category_rules": [
            {
                "keyword": mr.keyword,
                "category_id": mr.category_id,
                "priority": mr.priority,
                "is_system": mr.is_system,
            }
            for mr in merchant_rules
        ],
        "exchange_rates": [
            {
                "from_currency": er.from_currency,
                "to_currency": er.to_currency,
                "rate": str(quantize_rate(er.rate)),
                "as_of_date": er.as_of_date.isoformat(),
                "source": er.source,
            }
            for er in exchange_rates
        ],
        "transactions": [
            {
                "transaction_type": t.transaction_type,
                "account_id": t.account_id,
                "to_account_id": t.to_account_id,
                "category_id": t.category_id,
                "amount": str(quantize_money(t.amount)),
                "currency": t.currency,
                "fx_rate": str(quantize_rate(t.fx_rate)),
                "base_amount": (
                    str(quantize_money(t.base_amount)) if t.base_amount is not None else None
                ),
                "to_amount": str(quantize_money(t.to_amount)) if t.to_amount is not None else None,
                "occurred_on": t.occurred_on.isoformat(),
                "note": t.note,
                "source_group_expense_id": t.source_group_expense_id,
                "recurring_rule_id": t.recurring_rule_id,
                "receipt_fingerprint": t.receipt_fingerprint,
            }
            for t in transactions
        ],
    }


def _validate_and_parse_payload(
    payload: object,
) -> tuple[
    list[tuple[int, Category]],
    list[tuple[int, Account]],
    list[tuple[int, SplitGroup]],
    list[tuple[int, int, GroupMember]],
    list[tuple[int, int, int, GroupExpense]],
    list[tuple[int, int, ExpenseSplit]],
    list[tuple[int, int, int, SettlementRecord]],
    list[tuple[int, int, int, RecurringRule]],
    list[tuple[int, MerchantCategoryRule]],
    list[ExchangeRate],
    list[tuple[int, int | None, int | None, int | None, int | None, Transaction]],
]:
    if not isinstance(payload, dict):
        raise ValidationError("備份檔案格式無效：最外層必須為 JSON 物件。")
    version = payload.get("schema_version")
    if isinstance(version, bool) or version != BACKUP_SCHEMA_VERSION:
        raise ValidationError(f"不支援的備份格式版本（僅支援 v{BACKUP_SCHEMA_VERSION}）。")
    for key in _REQUIRED_KEYS:
        if key not in payload:
            raise ValidationError(f"備份檔案缺少必要欄位「{key}」。")

    categories: list[tuple[int, Category]] = []
    category_ids: set[int] = set()
    for item in _as_dict_list(payload, "categories"):
        old_id = _parse_int(item.get("id"), "categories.id")
        cat_type = CategoryType(_parse_str(item.get("category_type"), "categories.category_type"))
        row = Category(
            name=_parse_str(item.get("name"), "categories.name"),
            category_type=cat_type.value,
            is_system=_parse_bool(item.get("is_system"), "categories.is_system"),
            is_archived=_parse_bool(item.get("is_archived"), "categories.is_archived"),
        )
        categories.append((old_id, row))
        category_ids.add(old_id)

    accounts: list[tuple[int, Account]] = []
    account_ids: set[int] = set()
    for item in _as_dict_list(payload, "accounts"):
        old_id = _parse_int(item.get("id"), "accounts.id")
        acc_type = AccountType(_parse_str(item.get("account_type"), "accounts.account_type"))
        row_acc = Account(
            name=_parse_str(item.get("name"), "accounts.name"),
            account_type=acc_type.value,
            currency=_parse_str(item.get("currency"), "accounts.currency"),
            initial_balance=_parse_strict_decimal(
                item.get("initial_balance"), "accounts.initial_balance"
            ),
            is_default=_parse_bool(item.get("is_default"), "accounts.is_default"),
            is_archived=_parse_bool(item.get("is_archived"), "accounts.is_archived"),
        )
        accounts.append((old_id, row_acc))
        account_ids.add(old_id)

    groups: list[tuple[int, SplitGroup]] = []
    group_ids: set[int] = set()
    for item in _as_dict_list(payload, "split_groups"):
        old_id = _parse_int(item.get("id"), "split_groups.id")
        row_grp = SplitGroup(
            name=_parse_str(item.get("name"), "split_groups.name"),
            currency=_parse_str(item.get("currency"), "split_groups.currency"),
        )
        groups.append((old_id, row_grp))
        group_ids.add(old_id)

    members: list[tuple[int, int, GroupMember]] = []
    member_ids: set[int] = set()
    for item in _as_dict_list(payload, "group_members"):
        old_id = _parse_int(item.get("id"), "group_members.id")
        old_gid = _parse_int(item.get("group_id"), "group_members.group_id")
        if old_gid not in group_ids:
            raise ValidationError("備份成員參照了不存在的群組 ID。")
        row_mem = GroupMember(
            group_id=0,
            name=_parse_str(item.get("name"), "group_members.name"),
            is_self=_parse_bool(item.get("is_self"), "group_members.is_self"),
        )
        members.append((old_id, old_gid, row_mem))
        member_ids.add(old_id)

    expenses: list[tuple[int, int, int, GroupExpense]] = []
    expense_ids: set[int] = set()
    for item in _as_dict_list(payload, "group_expenses"):
        old_id = _parse_int(item.get("id"), "group_expenses.id")
        old_gid = _parse_int(item.get("group_id"), "group_expenses.group_id")
        old_payer = _parse_int(item.get("payer_member_id"), "group_expenses.payer_member_id")
        if old_gid not in group_ids or old_payer not in member_ids:
            raise ValidationError("備份群組支出參照了不存在的群組或成員 ID。")
        split_mode = SplitMode(_parse_str(item.get("split_mode"), "group_expenses.split_mode"))
        rounding = RoundingMode(
            _parse_str(item.get("rounding_mode"), "group_expenses.rounding_mode")
        )
        total_amt = _parse_strict_decimal(item.get("total_amount"), "group_expenses.total_amount")
        raw_fx = item.get("fx_rate")
        parsed_fx = (
            _parse_strict_rate(raw_fx, "group_expenses.fx_rate") if raw_fx is not None else ONE_RATE
        )
        raw_group_amt = item.get("group_amount")
        parsed_group_amt = (
            _parse_strict_decimal(raw_group_amt, "group_expenses.group_amount")
            if raw_group_amt is not None
            else total_amt
        )
        row_exp = GroupExpense(
            group_id=0,
            payer_member_id=0,
            description=_parse_str(item.get("description"), "group_expenses.description"),
            total_amount=total_amt,
            currency=_parse_str(item.get("currency"), "group_expenses.currency"),
            fx_rate=parsed_fx,
            group_amount=parsed_group_amt,
            split_mode=split_mode.value,
            rounding_mode=rounding.value,
            occurred_on=_parse_date(item.get("occurred_on"), "group_expenses.occurred_on"),
        )
        expenses.append((old_id, old_gid, old_payer, row_exp))
        expense_ids.add(old_id)

    splits: list[tuple[int, int, ExpenseSplit]] = []
    for item in _as_dict_list(payload, "expense_splits"):
        old_eid = _parse_int(item.get("group_expense_id"), "expense_splits.group_expense_id")
        old_mid = _parse_int(item.get("member_id"), "expense_splits.member_id")
        if old_eid not in expense_ids or old_mid not in member_ids:
            raise ValidationError("備份分攤明細參照了不存在的支出或成員 ID。")
        row_sp = ExpenseSplit(
            group_expense_id=0,
            member_id=0,
            share_amount=_parse_strict_decimal(
                item.get("share_amount"), "expense_splits.share_amount"
            ),
            share_weight=_parse_optional_decimal(
                item.get("share_weight"), "expense_splits.share_weight"
            ),
            original_share_amount=_parse_optional_decimal(
                item.get("original_share_amount"), "expense_splits.original_share_amount"
            ),
        )
        splits.append((old_eid, old_mid, row_sp))

    settlements: list[tuple[int, int, int, SettlementRecord]] = []
    for item in _as_dict_list(payload, "settlement_records"):
        old_gid = _parse_int(item.get("group_id"), "settlement_records.group_id")
        old_from = _parse_int(item.get("from_member_id"), "settlement_records.from_member_id")
        old_to = _parse_int(item.get("to_member_id"), "settlement_records.to_member_id")
        if old_gid not in group_ids or old_from not in member_ids or old_to not in member_ids:
            raise ValidationError("備份還款紀錄參照了不存在的群組或成員 ID。")
        row_set = SettlementRecord(
            group_id=0,
            from_member_id=0,
            to_member_id=0,
            amount=_parse_strict_decimal(item.get("amount"), "settlement_records.amount"),
            currency=_parse_str(item.get("currency"), "settlement_records.currency"),
            settled_on=_parse_date(item.get("settled_on"), "settlement_records.settled_on"),
            note=_parse_str(item.get("note"), "settlement_records.note"),
        )
        settlements.append((old_gid, old_from, old_to, row_set))

    recurring_rules: list[tuple[int, int, int, RecurringRule]] = []
    recurring_rule_ids: set[int] = set()
    raw_rules = payload.get("recurring_rules", [])
    if not isinstance(raw_rules, list) or not all(isinstance(item, dict) for item in raw_rules):
        raise ValidationError("備份檔案的「recurring_rules」格式無效。")
    for item in raw_rules:
        old_id = _parse_int(item.get("id"), "recurring_rules.id")
        rr_type = TransactionType(
            _parse_str(item.get("transaction_type"), "recurring_rules.transaction_type")
        )
        old_acc = _parse_int(item.get("account_id"), "recurring_rules.account_id")
        old_cat = _parse_int(item.get("category_id"), "recurring_rules.category_id")
        if old_acc not in account_ids or old_cat not in category_ids:
            raise ValidationError("備份定期規則參照了不存在的帳戶或分類 ID。")
        freq = RecurringFrequency(_parse_str(item.get("frequency"), "recurring_rules.frequency"))
        row_rr = RecurringRule(
            name=_parse_str(item.get("name"), "recurring_rules.name"),
            transaction_type=rr_type.value,
            account_id=0,
            category_id=0,
            amount=_parse_strict_decimal(item.get("amount"), "recurring_rules.amount"),
            currency=_parse_str(item.get("currency"), "recurring_rules.currency"),
            frequency=freq.value,
            day_of_month=_parse_optional_int(
                item.get("day_of_month"), "recurring_rules.day_of_month"
            ),
            weekday=_parse_optional_int(item.get("weekday"), "recurring_rules.weekday"),
            nth_weekday=_parse_optional_int(item.get("nth_weekday"), "recurring_rules.nth_weekday"),
            start_on=_parse_date(item.get("start_on"), "recurring_rules.start_on"),
            next_run_on=_parse_date(item.get("next_run_on"), "recurring_rules.next_run_on"),
            is_active=_parse_bool(item.get("is_active"), "recurring_rules.is_active"),
        )
        recurring_rules.append((old_id, old_acc, old_cat, row_rr))
        recurring_rule_ids.add(old_id)

    merchant_rules: list[tuple[int, MerchantCategoryRule]] = []
    raw_merchant_rules = payload.get("merchant_category_rules", [])
    if not isinstance(raw_merchant_rules, list) or not all(
        isinstance(item, dict) for item in raw_merchant_rules
    ):
        raise ValidationError("備份檔案的「merchant_category_rules」格式無效。")
    for item in raw_merchant_rules:
        old_mr_cat = _parse_int(item.get("category_id"), "merchant_category_rules.category_id")
        if old_mr_cat not in category_ids:
            raise ValidationError("備份商戶分類規則參照了不存在的分類 ID。")
        row_mr = MerchantCategoryRule(
            keyword=_parse_str(item.get("keyword"), "merchant_category_rules.keyword"),
            category_id=0,
            priority=_parse_int(item.get("priority"), "merchant_category_rules.priority"),
            is_system=_parse_bool(item.get("is_system"), "merchant_category_rules.is_system"),
        )
        merchant_rules.append((old_mr_cat, row_mr))

    exchange_rates: list[ExchangeRate] = []
    raw_exchange_rates = payload.get("exchange_rates", [])
    if not isinstance(raw_exchange_rates, list) or not all(
        isinstance(item, dict) for item in raw_exchange_rates
    ):
        raise ValidationError("備份檔案的「exchange_rates」格式無效。")
    for item in raw_exchange_rates:
        exchange_rates.append(
            ExchangeRate(
                from_currency=normalize_currency(
                    _parse_str(item.get("from_currency"), "exchange_rates.from_currency")
                ),
                to_currency=normalize_currency(
                    _parse_str(item.get("to_currency"), "exchange_rates.to_currency")
                ),
                rate=_parse_strict_rate(item.get("rate"), "exchange_rates.rate"),
                as_of_date=_parse_date(item.get("as_of_date"), "exchange_rates.as_of_date"),
                source=_parse_str(item.get("source", "manual"), "exchange_rates.source"),
            )
        )

    transactions: list[tuple[int, int | None, int | None, int | None, int | None, Transaction]] = []
    for item in _as_dict_list(payload, "transactions"):
        tx_type = TransactionType(
            _parse_str(item.get("transaction_type"), "transactions.transaction_type")
        )
        old_acc = _parse_int(item.get("account_id"), "transactions.account_id")
        old_to_acc = _parse_optional_int(item.get("to_account_id"), "transactions.to_account_id")
        old_tx_cat = _parse_optional_int(item.get("category_id"), "transactions.category_id")
        old_src_exp = _parse_optional_int(
            item.get("source_group_expense_id"), "transactions.source_group_expense_id"
        )
        old_rr_id = _parse_optional_int(
            item.get("recurring_rule_id"), "transactions.recurring_rule_id"
        )
        if old_acc not in account_ids:
            raise ValidationError("備份交易參照了不存在的帳戶 ID。")
        if old_to_acc is not None and old_to_acc not in account_ids:
            raise ValidationError("備份交易參照了不存在的轉入帳戶 ID。")
        if old_tx_cat is not None and old_tx_cat not in category_ids:
            raise ValidationError("備份交易參照了不存在的分類 ID。")
        if old_src_exp is not None and old_src_exp not in expense_ids:
            raise ValidationError("備份交易參照了不存在的群組支出 ID。")
        if old_rr_id is not None and old_rr_id not in recurring_rule_ids:
            raise ValidationError("備份交易參照了不存在的定期規則 ID。")

        raw_fp = item.get("receipt_fingerprint")
        if raw_fp is not None and not isinstance(raw_fp, str):
            raise ValidationError("備份交易的「receipt_fingerprint」格式無效。")

        raw_fx = item.get("fx_rate")
        parsed_fx = (
            _parse_strict_rate(raw_fx, "transactions.fx_rate") if raw_fx is not None else ONE_RATE
        )
        parsed_base_amount = _parse_optional_decimal(
            item.get("base_amount"), "transactions.base_amount"
        )
        parsed_to_amount = _parse_optional_decimal(item.get("to_amount"), "transactions.to_amount")

        row_tx = Transaction(
            transaction_type=tx_type.value,
            account_id=0,
            to_account_id=None,
            category_id=None,
            amount=_parse_strict_decimal(item.get("amount"), "transactions.amount"),
            currency=_parse_str(item.get("currency"), "transactions.currency"),
            fx_rate=parsed_fx,
            base_amount=parsed_base_amount,
            to_amount=parsed_to_amount,
            occurred_on=_parse_date(item.get("occurred_on"), "transactions.occurred_on"),
            note=_parse_str(item.get("note"), "transactions.note"),
            source_group_expense_id=None,
            recurring_rule_id=None,
            receipt_fingerprint=raw_fp,
        )
        transactions.append((old_acc, old_to_acc, old_tx_cat, old_src_exp, old_rr_id, row_tx))

    return (
        categories,
        accounts,
        groups,
        members,
        expenses,
        splits,
        settlements,
        recurring_rules,
        merchant_rules,
        exchange_rates,
        transactions,
    )


def restore_backup_payload(db: Session, payload: object) -> BackupRestoreSummary:
    """Validate and atomically restore all ledger tables from an exported backup payload."""
    try:
        (
            categories,
            accounts,
            groups,
            members,
            expenses,
            splits,
            settlements,
            recurring_rules,
            merchant_rules,
            exchange_rates,
            transactions,
        ) = _validate_and_parse_payload(payload)
    except ValueError as exc:
        raise ValidationError(f"備份資料包含無效欄位值：{exc}") from exc

    try:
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
        db.flush()

        cat_map: dict[int, int] = {}
        for old_id, cat_row in categories:
            db.add(cat_row)
            db.flush()
            cat_map[old_id] = cat_row.id

        acc_map: dict[int, int] = {}
        for old_id, acc_row in accounts:
            db.add(acc_row)
            db.flush()
            acc_map[old_id] = acc_row.id

        grp_map: dict[int, int] = {}
        for old_id, grp_row in groups:
            db.add(grp_row)
            db.flush()
            grp_map[old_id] = grp_row.id

        mem_map: dict[int, int] = {}
        for old_id, old_gid, mem_row in members:
            mem_row.group_id = grp_map[old_gid]
            db.add(mem_row)
            db.flush()
            mem_map[old_id] = mem_row.id

        exp_map: dict[int, int] = {}
        for old_id, old_gid, old_payer, exp_row in expenses:
            exp_row.group_id = grp_map[old_gid]
            exp_row.payer_member_id = mem_map[old_payer]
            db.add(exp_row)
            db.flush()
            exp_map[old_id] = exp_row.id

        for old_eid, old_mid, sp_row in splits:
            sp_row.group_expense_id = exp_map[old_eid]
            sp_row.member_id = mem_map[old_mid]
            db.add(sp_row)

        for old_gid, old_from, old_to, set_row in settlements:
            set_row.group_id = grp_map[old_gid]
            set_row.from_member_id = mem_map[old_from]
            set_row.to_member_id = mem_map[old_to]
            db.add(set_row)

        rr_map: dict[int, int] = {}
        for old_id, old_acc, old_cat, rr_row in recurring_rules:
            rr_row.account_id = acc_map[old_acc]
            rr_row.category_id = cat_map[old_cat]
            db.add(rr_row)
            db.flush()
            rr_map[old_id] = rr_row.id

        for old_mr_cat, mr_row in merchant_rules:
            mr_row.category_id = cat_map[old_mr_cat]
            db.add(mr_row)

        for er_row in exchange_rates:
            db.add(er_row)

        for old_acc, old_to_acc, old_tx_cat, old_src_exp, old_rr_id, tx_row in transactions:
            tx_row.account_id = acc_map[old_acc]
            tx_row.to_account_id = acc_map[old_to_acc] if old_to_acc is not None else None
            tx_row.category_id = cat_map[old_tx_cat] if old_tx_cat is not None else None
            tx_row.source_group_expense_id = (
                exp_map[old_src_exp] if old_src_exp is not None else None
            )
            tx_row.recurring_rule_id = rr_map[old_rr_id] if old_rr_id is not None else None
            db.add(tx_row)

        if isinstance(payload, dict) and "monthly_budget" in payload:
            raw_budget = payload.get("monthly_budget")
            db.execute(delete(AppSetting).where(AppSetting.key == MONTHLY_BUDGET_KEY))
            if raw_budget is not None:
                parsed_budget = _parse_strict_decimal(raw_budget, "monthly_budget")
                if parsed_budget <= Decimal("0"):
                    raise ValidationError("備份欄位「monthly_budget」必須大於 0。")
                db.add(AppSetting(key=MONTHLY_BUDGET_KEY, value=str(parsed_budget)))

        db.commit()
    except Exception:
        db.rollback()
        raise

    return BackupRestoreSummary(
        categories_restored=len(categories),
        accounts_restored=len(accounts),
        transactions_restored=len(transactions),
        groups_restored=len(groups),
        group_expenses_restored=len(expenses),
        settlements_restored=len(settlements),
        recurring_rules_restored=len(recurring_rules),
        merchant_rules_restored=len(merchant_rules),
        exchange_rates_restored=len(exchange_rates),
    )
