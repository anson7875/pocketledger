"""Application service layer for Split Groups, Group Members, and Group Expenses."""

from collections.abc import Sequence
from dataclasses import dataclass
from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import delete, func, or_, select
from sqlalchemy.orm import Session

from pocketledger.db.models import (
    Account,
    Category,
    CategoryType,
    ExpenseSplit,
    GroupExpense,
    GroupMember,
    RoundingMode,
    SettlementRecord,
    SplitGroup,
    SplitMode,
    Transaction,
    TransactionType,
)
from pocketledger.domain.errors import (
    ConflictError,
    NotFoundError,
    ResourceInUseError,
    ValidationError,
)
from pocketledger.domain.fx import ONE_RATE, normalize_currency, quantize_rate
from pocketledger.domain.money import ZERO, quantize_money
from pocketledger.domain.splitting import SplitInput, calculate_multi_currency_expense_splits
from pocketledger.services import fx as fx_service


@dataclass(frozen=True, slots=True)
class GroupMemberView:
    """Member representation inside a Split Group."""

    id: int
    group_id: int
    name: str
    is_self: bool
    created_at: datetime
    updated_at: datetime


@dataclass(frozen=True, slots=True)
class ExpenseSplitView:
    """Individual Group Member's split on a Group Expense."""

    member_id: int
    member_name: str
    is_self: bool
    share_amount: Decimal
    share_weight: Decimal | None
    original_share_amount: Decimal | None = None


@dataclass(frozen=True, slots=True)
class GroupExpenseView:
    """Group Expense enriched with payer and per-member Expense Splits."""

    id: int
    group_id: int
    payer_member_id: int
    payer_name: str
    description: str
    total_amount: Decimal
    currency: str
    fx_rate: Decimal
    group_amount: Decimal
    group_currency: str
    split_mode: SplitMode
    rounding_mode: RoundingMode
    occurred_on: date
    splits: list[ExpenseSplitView]
    synced_transaction_id: int | None
    synced_account_id: int | None
    synced_category_id: int | None
    created_at: datetime
    updated_at: datetime


@dataclass(frozen=True, slots=True)
class SplitGroupSummary:
    """Summary card representation of a Split Group."""

    id: int
    name: str
    currency: str
    member_count: int
    expense_count: int
    total_spent: Decimal
    created_at: datetime
    updated_at: datetime


@dataclass(frozen=True, slots=True)
class SplitGroupDetail:
    """Full Split Group view including members and Group Expenses."""

    id: int
    name: str
    currency: str
    members: list[GroupMemberView]
    expenses: list[GroupExpenseView]
    total_spent: Decimal
    created_at: datetime
    updated_at: datetime


def _normalize_group_name(name: str) -> str:
    cleaned = name.strip()
    if not cleaned:
        raise ValidationError("群組名稱不可為空。")
    if len(cleaned) > 80:
        raise ValidationError("群組名稱不可超過 80 個字元。")
    return cleaned


def _normalize_member_name(name: str) -> str:
    cleaned = name.strip()
    if not cleaned:
        raise ValidationError("成員名稱不可為空。")
    if len(cleaned) > 60:
        raise ValidationError("成員名稱不可超過 60 個字元。")
    return cleaned


def _normalize_description(description: str) -> str:
    cleaned = description.strip()
    if not cleaned:
        raise ValidationError("消費項目說明不可為空。")
    if len(cleaned) > 200:
        raise ValidationError("消費項目說明不可超過 200 個字元。")
    return cleaned


def _normalize_currency(currency: str) -> str:
    cleaned = currency.strip().upper()
    if len(cleaned) != 3 or not cleaned.isalpha():
        raise ValidationError("幣別代碼必須為 3 碼英文字母（例如 HKD）。")
    return cleaned


def _get_group_row(db: Session, group_id: int) -> SplitGroup:
    group = db.get(SplitGroup, group_id)
    if group is None:
        raise NotFoundError(f"找不到分帳群組（ID: {group_id}）。")
    return group


def _get_member_row(db: Session, group_id: int, member_id: int) -> GroupMember:
    member = db.execute(
        select(GroupMember).where(
            GroupMember.id == member_id,
            GroupMember.group_id == group_id,
        )
    ).scalar_one_or_none()
    if member is None:
        raise NotFoundError(f"找不到群組成員（ID: {member_id}）。")
    return member


def _get_expense_row(db: Session, group_id: int, expense_id: int) -> GroupExpense:
    expense = db.execute(
        select(GroupExpense).where(
            GroupExpense.id == expense_id,
            GroupExpense.group_id == group_id,
        )
    ).scalar_one_or_none()
    if expense is None:
        raise NotFoundError(f"找不到群組消費（ID: {expense_id}）。")
    return expense


def _to_member_view(member: GroupMember) -> GroupMemberView:
    return GroupMemberView(
        id=member.id,
        group_id=member.group_id,
        name=member.name,
        is_self=member.is_self,
        created_at=member.created_at,
        updated_at=member.updated_at,
    )


def _effective_group_amount(exp: GroupExpense) -> Decimal:
    return quantize_money(exp.group_amount if exp.group_amount is not None else exp.total_amount)


def _hydrate_expenses(
    db: Session,
    expenses: Sequence[GroupExpense],
    members_by_id: dict[int, GroupMember],
    *,
    group_currency: str,
) -> list[GroupExpenseView]:
    if not expenses:
        return []

    expense_ids = [exp.id for exp in expenses]
    split_rows = list(
        db.execute(
            select(ExpenseSplit)
            .where(ExpenseSplit.group_expense_id.in_(expense_ids))
            .order_by(ExpenseSplit.id.asc())
        )
        .scalars()
        .all()
    )
    splits_by_expense: dict[int, list[ExpenseSplitView]] = {}
    for split in split_rows:
        member = members_by_id.get(split.member_id)
        splits_by_expense.setdefault(split.group_expense_id, []).append(
            ExpenseSplitView(
                member_id=split.member_id,
                member_name=member.name if member is not None else "",
                is_self=member.is_self if member is not None else False,
                share_amount=split.share_amount,
                share_weight=split.share_weight,
                original_share_amount=split.original_share_amount,
            )
        )

    synced_rows = db.execute(
        select(
            Transaction.source_group_expense_id,
            Transaction.id,
            Transaction.account_id,
            Transaction.category_id,
        ).where(Transaction.source_group_expense_id.in_(expense_ids))
    ).all()
    synced_by_expense: dict[int, tuple[int, int, int | None]] = {
        src_id: (tx_id, account_id, category_id)
        for src_id, tx_id, account_id, category_id in synced_rows
        if src_id is not None
    }

    views: list[GroupExpenseView] = []
    for exp in expenses:
        payer = members_by_id.get(exp.payer_member_id)
        sync_info = synced_by_expense.get(exp.id)
        views.append(
            GroupExpenseView(
                id=exp.id,
                group_id=exp.group_id,
                payer_member_id=exp.payer_member_id,
                payer_name=payer.name if payer is not None else "",
                description=exp.description,
                total_amount=exp.total_amount,
                currency=exp.currency,
                fx_rate=quantize_rate(exp.fx_rate),
                group_amount=_effective_group_amount(exp),
                group_currency=group_currency,
                split_mode=SplitMode(exp.split_mode),
                rounding_mode=RoundingMode(exp.rounding_mode),
                occurred_on=exp.occurred_on,
                splits=splits_by_expense.get(exp.id, []),
                synced_transaction_id=sync_info[0] if sync_info is not None else None,
                synced_account_id=sync_info[1] if sync_info is not None else None,
                synced_category_id=sync_info[2] if sync_info is not None else None,
                created_at=exp.created_at,
                updated_at=exp.updated_at,
            )
        )
    return views


def list_groups(db: Session) -> list[SplitGroupSummary]:
    """List all Split Groups with member counts and Decimal total spending."""
    groups = list(db.execute(select(SplitGroup).order_by(SplitGroup.id.desc())).scalars().all())
    if not groups:
        return []

    member_counts = dict(
        db.execute(select(GroupMember.group_id, func.count()).group_by(GroupMember.group_id)).all()
    )
    expense_rows = db.execute(
        select(GroupExpense.group_id, GroupExpense.total_amount, GroupExpense.group_amount)
    ).all()
    expense_counts: dict[int, int] = {}
    totals_by_group: dict[int, Decimal] = {}
    for gid, total_amt, group_amt in expense_rows:
        expense_counts[gid] = expense_counts.get(gid, 0) + 1
        effective_amt = group_amt if group_amt is not None else total_amt
        totals_by_group[gid] = totals_by_group.get(gid, ZERO) + quantize_money(effective_amt)

    return [
        SplitGroupSummary(
            id=g.id,
            name=g.name,
            currency=g.currency,
            member_count=int(member_counts.get(g.id, 0)),
            expense_count=expense_counts.get(g.id, 0),
            total_spent=quantize_money(totals_by_group.get(g.id, ZERO)),
            created_at=g.created_at,
            updated_at=g.updated_at,
        )
        for g in groups
    ]


def get_group(db: Session, group_id: int) -> SplitGroupDetail:
    """Fetch a Split Group with members (Self Member first) and Group Expenses."""
    group = _get_group_row(db, group_id)
    members = list(
        db.execute(
            select(GroupMember)
            .where(GroupMember.group_id == group_id)
            .order_by(GroupMember.is_self.desc(), GroupMember.id.asc())
        )
        .scalars()
        .all()
    )
    members_by_id = {m.id: m for m in members}
    expenses = list(
        db.execute(
            select(GroupExpense)
            .where(GroupExpense.group_id == group_id)
            .order_by(GroupExpense.occurred_on.desc(), GroupExpense.id.desc())
        )
        .scalars()
        .all()
    )
    total_spent = quantize_money(
        sum((_effective_group_amount(exp) for exp in expenses), start=ZERO)
    )
    return SplitGroupDetail(
        id=group.id,
        name=group.name,
        currency=group.currency,
        members=[_to_member_view(m) for m in members],
        expenses=_hydrate_expenses(db, expenses, members_by_id, group_currency=group.currency),
        total_spent=total_spent,
        created_at=group.created_at,
        updated_at=group.updated_at,
    )


def create_group(
    db: Session,
    *,
    name: str,
    member_names: Sequence[str] = (),
    self_name: str = "我",
    currency: str = "HKD",
) -> SplitGroupDetail:
    """Create a Split Group with an automatic Self Member and named friends."""
    cleaned_name = _normalize_group_name(name)
    cleaned_self = _normalize_member_name(self_name)
    cleaned_currency = _normalize_currency(currency)

    seen_names: set[str] = {cleaned_self}
    cleaned_friends: list[str] = []
    for raw_member in member_names:
        if not raw_member.strip():
            continue
        cleaned_member = _normalize_member_name(raw_member)
        if cleaned_member in seen_names:
            raise ConflictError(f"成員名稱「{cleaned_member}」重複。")
        seen_names.add(cleaned_member)
        cleaned_friends.append(cleaned_member)

    group = SplitGroup(name=cleaned_name, currency=cleaned_currency)
    db.add(group)
    db.flush()

    db.add(GroupMember(group_id=group.id, name=cleaned_self, is_self=True))
    for friend_name in cleaned_friends:
        db.add(GroupMember(group_id=group.id, name=friend_name, is_self=False))

    db.commit()
    return get_group(db, group.id)


def rename_group(db: Session, group_id: int, *, name: str) -> SplitGroupDetail:
    """Rename an existing Split Group."""
    group = _get_group_row(db, group_id)
    group.name = _normalize_group_name(name)
    db.commit()
    return get_group(db, group_id)


def delete_group(db: Session, group_id: int) -> None:
    """Delete a Split Group and its settlements, expenses, linked shares, and members."""
    group = _get_group_row(db, group_id)
    expense_ids = list(
        db.execute(select(GroupExpense.id).where(GroupExpense.group_id == group_id)).scalars().all()
    )
    if expense_ids:
        db.execute(delete(Transaction).where(Transaction.source_group_expense_id.in_(expense_ids)))
    db.execute(delete(SettlementRecord).where(SettlementRecord.group_id == group_id))
    db.execute(delete(GroupExpense).where(GroupExpense.group_id == group_id))
    db.flush()
    db.delete(group)
    db.commit()


def add_member(db: Session, group_id: int, *, name: str) -> GroupMemberView:
    """Add a lightweight named Group Member to a Split Group."""
    _get_group_row(db, group_id)
    cleaned_name = _normalize_member_name(name)
    existing = db.execute(
        select(GroupMember).where(
            GroupMember.group_id == group_id,
            GroupMember.name == cleaned_name,
        )
    ).scalar_one_or_none()
    if existing is not None:
        raise ConflictError(f"成員「{cleaned_name}」已存在於此群組。")

    member = GroupMember(group_id=group_id, name=cleaned_name, is_self=False)
    db.add(member)
    db.commit()
    db.refresh(member)
    return _to_member_view(member)


def rename_member(
    db: Session,
    group_id: int,
    member_id: int,
    *,
    name: str,
) -> GroupMemberView:
    """Rename any Group Member (including Self Member)."""
    member = _get_member_row(db, group_id, member_id)
    cleaned_name = _normalize_member_name(name)
    dup = db.execute(
        select(GroupMember).where(
            GroupMember.group_id == group_id,
            GroupMember.name == cleaned_name,
            GroupMember.id != member_id,
        )
    ).scalar_one_or_none()
    if dup is not None:
        raise ConflictError(f"成員「{cleaned_name}」已存在於此群組。")

    member.name = cleaned_name
    db.commit()
    db.refresh(member)
    return _to_member_view(member)


def delete_member(db: Session, group_id: int, member_id: int) -> None:
    """Remove an unused non-self Group Member."""
    member = _get_member_row(db, group_id, member_id)
    if member.is_self:
        raise ValidationError("無法刪除群組內的「我」成員，僅可修改名稱。")

    in_use_as_payer = (
        db.execute(select(GroupExpense.id).where(GroupExpense.payer_member_id == member_id)).first()
        is not None
    )
    in_use_in_split = (
        db.execute(select(ExpenseSplit.id).where(ExpenseSplit.member_id == member_id)).first()
        is not None
    )
    in_use_in_settlement = (
        db.execute(
            select(SettlementRecord.id).where(
                or_(
                    SettlementRecord.from_member_id == member_id,
                    SettlementRecord.to_member_id == member_id,
                )
            )
        ).first()
        is not None
    )
    if in_use_as_payer or in_use_in_split or in_use_in_settlement:
        raise ResourceInUseError("此成員已有分帳或結算紀錄，無法刪除。")

    db.delete(member)
    db.commit()


def _validate_group_participants(
    db: Session,
    group_id: int,
    payer_member_id: int,
    participants: Sequence[SplitInput],
) -> dict[int, GroupMember]:
    members = list(
        db.execute(select(GroupMember).where(GroupMember.group_id == group_id)).scalars().all()
    )
    members_by_id = {m.id: m for m in members}
    if payer_member_id not in members_by_id:
        raise ValidationError("付款人必須為此群組的成員。")
    for p in participants:
        if p.member_id not in members_by_id:
            raise ValidationError("分帳成員必須為此群組的成員。")
    return members_by_id


def _build_split_rows(
    group_expense_id: int,
    split_mode: SplitMode,
    participants: Sequence[SplitInput],
    computed_amounts: dict[int, Decimal],
    original_amounts: dict[int, Decimal] | None = None,
) -> list[ExpenseSplit]:
    weights_by_member = {p.member_id: p.shares for p in participants}
    rows: list[ExpenseSplit] = []
    for p in participants:
        weight: Decimal | None = None
        if split_mode == SplitMode.SHARES and weights_by_member[p.member_id] is not None:
            weight = quantize_money(weights_by_member[p.member_id] or ZERO)
        rows.append(
            ExpenseSplit(
                group_expense_id=group_expense_id,
                member_id=p.member_id,
                share_amount=computed_amounts[p.member_id],
                share_weight=weight,
                original_share_amount=(
                    original_amounts[p.member_id] if original_amounts is not None else None
                ),
            )
        )
    return rows


def _resolve_sync_account(db: Session, personal_account_id: int | None) -> Account:
    if personal_account_id is not None:
        account = db.get(Account, personal_account_id)
        if account is None:
            raise NotFoundError(f"找不到個人帳戶（ID: {personal_account_id}）。")
        if account.is_archived:
            raise ValidationError("已封存的個人帳戶無法接收同步分帳支出。")
        return account

    account = (
        db.execute(
            select(Account)
            .where(Account.is_archived.is_(False))
            .order_by(Account.is_default.desc(), Account.id.asc())
        )
        .scalars()
        .first()
    )
    if account is None:
        raise ValidationError("找不到可用的個人帳戶以同步個人份額，請先建立未封存帳戶。")
    return account


def _resolve_sync_category(db: Session, personal_category_id: int | None) -> Category:
    if personal_category_id is not None:
        category = db.get(Category, personal_category_id)
        if category is None:
            raise NotFoundError(f"找不到支出分類（ID: {personal_category_id}）。")
        if category.is_archived:
            raise ValidationError("已封存的分類無法用於同步分帳支出。")
        if category.category_type != CategoryType.EXPENSE.value:
            raise ValidationError("同步個人份額只能使用支出分類。")
        return category

    preferred = (
        db.execute(
            select(Category)
            .where(
                Category.category_type == CategoryType.EXPENSE.value,
                Category.is_archived.is_(False),
                Category.name == "其他",
            )
            .order_by(Category.id.asc())
        )
        .scalars()
        .first()
    )
    if preferred is not None:
        return preferred

    fallback = (
        db.execute(
            select(Category)
            .where(
                Category.category_type == CategoryType.EXPENSE.value,
                Category.is_archived.is_(False),
            )
            .order_by(Category.id.asc())
        )
        .scalars()
        .first()
    )
    if fallback is None:
        raise ValidationError("找不到可用的支出分類以同步個人份額。")
    return fallback


def _sync_personal_share_transaction(
    db: Session,
    *,
    expense: GroupExpense,
    group_currency: str,
    members_by_id: dict[int, GroupMember],
    computed_amounts: dict[int, Decimal],
    sync_personal_share: bool | None,
    personal_account_id: int | None,
    personal_category_id: int | None,
    base_currency: str = "HKD",
) -> None:
    """Atomically upsert or delete the linked personal Expense Transaction for Self's share."""
    existing_tx = db.execute(
        select(Transaction).where(Transaction.source_group_expense_id == expense.id)
    ).scalar_one_or_none()

    sync_enabled = (existing_tx is not None) if sync_personal_share is None else sync_personal_share
    self_member = next((member for member in members_by_id.values() if member.is_self), None)
    self_share = computed_amounts.get(self_member.id, ZERO) if self_member is not None else ZERO

    if not sync_enabled or self_share <= ZERO:
        if existing_tx is not None:
            db.delete(existing_tx)
        return

    target_account_id = (
        personal_account_id
        if personal_account_id is not None
        else (existing_tx.account_id if existing_tx is not None else None)
    )
    target_category_id = (
        personal_category_id
        if personal_category_id is not None
        else (existing_tx.category_id if existing_tx is not None else None)
    )
    account = _resolve_sync_account(db, target_account_id)
    category = _resolve_sync_category(db, target_category_id)
    note_text = f"[分帳] {expense.description}"[:200]

    norm_group = normalize_currency(group_currency)
    norm_base = normalize_currency(base_currency)
    if norm_group == norm_base:
        tx_fx_rate = ONE_RATE
        tx_base_amount = self_share
    else:
        from pocketledger.domain.fx import convert_amount

        tx_fx_rate = fx_service.resolve_rate(
            db,
            from_currency=norm_group,
            to_currency=norm_base,
            as_of_date=expense.occurred_on,
        )
        tx_base_amount = convert_amount(self_share, tx_fx_rate)

    if existing_tx is None:
        db.add(
            Transaction(
                transaction_type=TransactionType.EXPENSE.value,
                account_id=account.id,
                to_account_id=None,
                category_id=category.id,
                amount=self_share,
                currency=norm_group,
                fx_rate=tx_fx_rate,
                base_amount=tx_base_amount,
                occurred_on=expense.occurred_on,
                note=note_text,
                source_group_expense_id=expense.id,
            )
        )
    else:
        existing_tx.transaction_type = TransactionType.EXPENSE.value
        existing_tx.account_id = account.id
        existing_tx.to_account_id = None
        existing_tx.category_id = category.id
        existing_tx.amount = self_share
        existing_tx.currency = norm_group
        existing_tx.fx_rate = tx_fx_rate
        existing_tx.base_amount = tx_base_amount
        existing_tx.occurred_on = expense.occurred_on
        existing_tx.note = note_text


def create_group_expense(
    db: Session,
    group_id: int,
    *,
    payer_member_id: int,
    description: str,
    total_amount: Decimal,
    split_mode: SplitMode,
    rounding_mode: RoundingMode = RoundingMode.INTEGER,
    splits: Sequence[SplitInput],
    occurred_on: date | None = None,
    currency: str | None = None,
    fx_rate: Decimal | None = None,
    group_amount: Decimal | None = None,
    sync_personal_share: bool = False,
    personal_account_id: int | None = None,
    personal_category_id: int | None = None,
    base_currency: str = "HKD",
) -> GroupExpenseView:
    """Create a Group Expense, Expense Splits, and optional Synced Personal Share."""
    group = _get_group_row(db, group_id)
    cleaned_desc = _normalize_description(description)
    members_by_id = _validate_group_participants(db, group_id, payer_member_id, splits)
    target_currency = normalize_currency(currency) if currency is not None else group.currency
    tx_date = occurred_on or date.today()

    effective_fx_rate = fx_rate
    if target_currency != group.currency and effective_fx_rate is None and group_amount is None:
        effective_fx_rate = fx_service.resolve_rate(
            db,
            from_currency=target_currency,
            to_currency=group.currency,
            as_of_date=tx_date,
        )

    result = calculate_multi_currency_expense_splits(
        total_amount=total_amount,
        expense_currency=target_currency,
        group_currency=group.currency,
        payer_member_id=payer_member_id,
        split_mode=split_mode,
        rounding_mode=rounding_mode,
        participants=splits,
        fx_rate=effective_fx_rate,
        group_amount=group_amount,
    )

    try:
        expense = GroupExpense(
            group_id=group.id,
            payer_member_id=payer_member_id,
            description=cleaned_desc,
            total_amount=result.total_amount,
            currency=result.expense_currency,
            fx_rate=result.fx_rate,
            group_amount=result.group_amount,
            split_mode=split_mode.value,
            rounding_mode=rounding_mode.value,
            occurred_on=tx_date,
        )
        db.add(expense)
        db.flush()

        for row in _build_split_rows(
            expense.id,
            split_mode,
            splits,
            result.group_splits,
            result.original_splits,
        ):
            db.add(row)

        _sync_personal_share_transaction(
            db,
            expense=expense,
            group_currency=group.currency,
            members_by_id=members_by_id,
            computed_amounts=result.group_splits,
            sync_personal_share=sync_personal_share,
            personal_account_id=personal_account_id,
            personal_category_id=personal_category_id,
            base_currency=base_currency,
        )

        db.commit()
    except Exception:
        db.rollback()
        raise

    db.refresh(expense)
    return _hydrate_expenses(db, [expense], members_by_id, group_currency=group.currency)[0]


def update_group_expense(
    db: Session,
    group_id: int,
    expense_id: int,
    *,
    payer_member_id: int | None = None,
    description: str | None = None,
    total_amount: Decimal | None = None,
    split_mode: SplitMode | None = None,
    rounding_mode: RoundingMode | None = None,
    splits: Sequence[SplitInput] | None = None,
    occurred_on: date | None = None,
    currency: str | None = None,
    fx_rate: Decimal | None = None,
    group_amount: Decimal | None = None,
    sync_personal_share: bool | None = None,
    personal_account_id: int | None = None,
    personal_category_id: int | None = None,
    base_currency: str = "HKD",
) -> GroupExpenseView:
    """Update a Group Expense and atomically sync splits and personal share."""
    group = _get_group_row(db, group_id)
    expense = _get_expense_row(db, group_id, expense_id)
    target_payer = payer_member_id if payer_member_id is not None else expense.payer_member_id
    target_desc = (
        _normalize_description(description) if description is not None else expense.description
    )
    target_total = (
        quantize_money(total_amount) if total_amount is not None else expense.total_amount
    )
    target_currency = normalize_currency(currency) if currency is not None else expense.currency
    target_mode = split_mode if split_mode is not None else SplitMode(expense.split_mode)
    target_rounding = (
        rounding_mode if rounding_mode is not None else RoundingMode(expense.rounding_mode)
    )
    target_date = occurred_on if occurred_on is not None else expense.occurred_on

    if splits is None:
        existing_rows = list(
            db.execute(
                select(ExpenseSplit)
                .where(ExpenseSplit.group_expense_id == expense.id)
                .order_by(ExpenseSplit.id.asc())
            )
            .scalars()
            .all()
        )
        target_participants = [
            SplitInput(
                member_id=row.member_id,
                exact_amount=(
                    row.original_share_amount
                    if row.original_share_amount is not None
                    else row.share_amount
                ),
                shares=row.share_weight,
            )
            for row in existing_rows
        ]
    else:
        target_participants = list(splits)

    members_by_id = _validate_group_participants(db, group_id, target_payer, target_participants)

    effective_fx_rate: Decimal | None
    effective_group_amount: Decimal | None
    if target_currency == group.currency:
        effective_fx_rate = fx_rate
        effective_group_amount = group_amount
    elif group_amount is not None:
        effective_fx_rate = None
        effective_group_amount = group_amount
    elif fx_rate is not None:
        effective_fx_rate = fx_rate
        effective_group_amount = None
    elif target_currency == expense.currency:
        if (
            target_total == quantize_money(expense.total_amount)
            and expense.group_amount is not None
        ):
            effective_fx_rate = None
            effective_group_amount = expense.group_amount
        else:
            effective_fx_rate = expense.fx_rate
            effective_group_amount = None
    else:
        effective_fx_rate = fx_service.resolve_rate(
            db,
            from_currency=target_currency,
            to_currency=group.currency,
            as_of_date=target_date,
        )
        effective_group_amount = None

    result = calculate_multi_currency_expense_splits(
        total_amount=target_total,
        expense_currency=target_currency,
        group_currency=group.currency,
        payer_member_id=target_payer,
        split_mode=target_mode,
        rounding_mode=target_rounding,
        participants=target_participants,
        fx_rate=effective_fx_rate,
        group_amount=effective_group_amount,
    )

    try:
        expense.payer_member_id = target_payer
        expense.description = target_desc
        expense.total_amount = result.total_amount
        expense.currency = result.expense_currency
        expense.fx_rate = result.fx_rate
        expense.group_amount = result.group_amount
        expense.split_mode = target_mode.value
        expense.rounding_mode = target_rounding.value
        if occurred_on is not None:
            expense.occurred_on = occurred_on

        db.execute(delete(ExpenseSplit).where(ExpenseSplit.group_expense_id == expense.id))
        db.flush()

        for row in _build_split_rows(
            expense.id,
            target_mode,
            target_participants,
            result.group_splits,
            result.original_splits,
        ):
            db.add(row)

        _sync_personal_share_transaction(
            db,
            expense=expense,
            group_currency=group.currency,
            members_by_id=members_by_id,
            computed_amounts=result.group_splits,
            sync_personal_share=sync_personal_share,
            personal_account_id=personal_account_id,
            personal_category_id=personal_category_id,
            base_currency=base_currency,
        )

        db.commit()
    except Exception:
        db.rollback()
        raise

    db.refresh(expense)
    return _hydrate_expenses(db, [expense], members_by_id, group_currency=group.currency)[0]


def delete_group_expense(db: Session, group_id: int, expense_id: int) -> None:
    """Delete a Group Expense, its Expense Splits, and any Synced Personal Share."""
    expense = _get_expense_row(db, group_id, expense_id)
    db.execute(delete(Transaction).where(Transaction.source_group_expense_id == expense.id))
    db.delete(expense)
    db.commit()
