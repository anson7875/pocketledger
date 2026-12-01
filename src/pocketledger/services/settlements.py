"""Application service layer for Split Group Net Balances and Settlement Records."""

from dataclasses import dataclass
from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import select
from sqlalchemy.orm import Session

from pocketledger.db.models import GroupMember, SettlementRecord, SplitGroup
from pocketledger.domain.errors import NotFoundError, ValidationError
from pocketledger.domain.money import ZERO, quantize_money
from pocketledger.domain.settlements import (
    MemberBalance,
    SuggestedTransfer,
    calculate_net_balances,
    compute_settlement_plan,
    format_settlement_summary,
)
from pocketledger.services.groups import get_group


@dataclass(frozen=True, slots=True)
class SettlementRecordView:
    """Confirmed Settlement Record enriched with member names."""

    id: int
    group_id: int
    from_member_id: int
    from_member_name: str
    to_member_id: int
    to_member_name: str
    amount: Decimal
    currency: str
    settled_on: date
    note: str
    created_at: datetime


@dataclass(frozen=True, slots=True)
class GroupSettlementOverview:
    """Complete settlement snapshot for a Split Group."""

    group_id: int
    group_name: str
    currency: str
    total_spent: Decimal
    balances: list[MemberBalance]
    suggested_transfers: list[SuggestedTransfer]
    records: list[SettlementRecordView]
    summary_text: str


def _get_group_or_raise(db: Session, group_id: int) -> SplitGroup:
    group = db.get(SplitGroup, group_id)
    if group is None:
        raise NotFoundError(f"找不到分帳群組（ID: {group_id}）。")
    return group


def _get_member_or_raise(db: Session, group_id: int, member_id: int, label: str) -> GroupMember:
    member = db.execute(
        select(GroupMember).where(
            GroupMember.id == member_id,
            GroupMember.group_id == group_id,
        )
    ).scalar_one_or_none()
    if member is None:
        raise NotFoundError(f"找不到{label}（ID: {member_id}）。")
    return member


def _normalize_note(note: str) -> str:
    cleaned = note.strip()
    if len(cleaned) > 200:
        raise ValidationError("備註不可超過 200 個字元。")
    return cleaned


def _to_record_view(
    record: SettlementRecord,
    member_names: dict[int, str],
) -> SettlementRecordView:
    return SettlementRecordView(
        id=record.id,
        group_id=record.group_id,
        from_member_id=record.from_member_id,
        from_member_name=member_names.get(record.from_member_id, ""),
        to_member_id=record.to_member_id,
        to_member_name=member_names.get(record.to_member_id, ""),
        amount=record.amount,
        currency=record.currency,
        settled_on=record.settled_on,
        note=record.note,
        created_at=record.created_at,
    )


def get_group_settlements(db: Session, group_id: int) -> GroupSettlementOverview:
    """Compute Net Balances, minimum-transfer Settlement Plan, and Settlement Records."""
    detail = get_group(db, group_id)
    member_tuples = [(m.id, m.name, m.is_self) for m in detail.members]
    member_names = {m.id: m.name for m in detail.members}

    expense_tuples = [
        (
            exp.payer_member_id,
            exp.total_amount,
            [(sp.member_id, sp.share_amount) for sp in exp.splits],
        )
        for exp in detail.expenses
    ]

    record_rows = list(
        db.execute(
            select(SettlementRecord)
            .where(SettlementRecord.group_id == group_id)
            .order_by(SettlementRecord.settled_on.desc(), SettlementRecord.id.desc())
        )
        .scalars()
        .all()
    )
    settlement_tuples = [(rec.from_member_id, rec.to_member_id, rec.amount) for rec in record_rows]

    balances = calculate_net_balances(
        members=member_tuples,
        expenses=expense_tuples,
        settlements=settlement_tuples,
    )
    plan = compute_settlement_plan(balances)
    summary = format_settlement_summary(
        group_name=detail.name,
        currency=detail.currency,
        total_spent=detail.total_spent,
        plan=plan,
    )

    return GroupSettlementOverview(
        group_id=detail.id,
        group_name=detail.name,
        currency=detail.currency,
        total_spent=detail.total_spent,
        balances=balances,
        suggested_transfers=plan,
        records=[_to_record_view(rec, member_names) for rec in record_rows],
        summary_text=summary,
    )


def create_settlement_record(
    db: Session,
    group_id: int,
    *,
    from_member_id: int,
    to_member_id: int,
    amount: Decimal,
    settled_on: date | None = None,
    note: str = "",
) -> SettlementRecordView:
    """Persist a confirmed Settlement Record between two members of a Split Group."""
    group = _get_group_or_raise(db, group_id)
    if from_member_id == to_member_id:
        raise ValidationError("付款人與收款人不可為同一位成員。")

    from_member = _get_member_or_raise(db, group_id, from_member_id, "付款成員")
    to_member = _get_member_or_raise(db, group_id, to_member_id, "收款成員")

    q_amount = quantize_money(amount)
    if q_amount <= ZERO:
        raise ValidationError("結算金額必須大於 0。")

    cleaned_note = _normalize_note(note)
    record = SettlementRecord(
        group_id=group.id,
        from_member_id=from_member.id,
        to_member_id=to_member.id,
        amount=q_amount,
        currency=group.currency,
        settled_on=settled_on or date.today(),
        note=cleaned_note,
    )
    db.add(record)
    db.commit()
    db.refresh(record)
    return _to_record_view(record, {from_member.id: from_member.name, to_member.id: to_member.name})


def delete_settlement_record(db: Session, group_id: int, settlement_id: int) -> None:
    """Delete a Settlement Record to restore prior Net Balances."""
    record = db.execute(
        select(SettlementRecord).where(
            SettlementRecord.id == settlement_id,
            SettlementRecord.group_id == group_id,
        )
    ).scalar_one_or_none()
    if record is None:
        raise NotFoundError(f"找不到結算紀錄（ID: {settlement_id}）。")
    db.delete(record)
    db.commit()
