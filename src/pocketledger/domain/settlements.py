"""Pure domain logic for Net Balance calculation and minimum-transfer Settlement Plans."""

from collections.abc import Sequence
from dataclasses import dataclass
from decimal import Decimal

from pocketledger.domain.money import ZERO, format_money, quantize_money


@dataclass(frozen=True, slots=True)
class MemberBalance:
    """Signed Net Balance for a Group Member within a Split Group."""

    member_id: int
    member_name: str
    is_self: bool
    net_balance: Decimal


@dataclass(frozen=True, slots=True)
class SuggestedTransfer:
    """One suggested transfer in a minimum-transfer Settlement Plan."""

    from_member_id: int
    from_member_name: str
    to_member_id: int
    to_member_name: str
    amount: Decimal


def calculate_net_balances(
    *,
    members: Sequence[tuple[int, str, bool]],
    expenses: Sequence[tuple[int, Decimal, Sequence[tuple[int, Decimal]]]],
    settlements: Sequence[tuple[int, int, Decimal]],
) -> list[MemberBalance]:
    """Compute signed Net Balance per member from Group Expenses and Settlement Records.

    members: [(member_id, member_name, is_self)]
    expenses: [(payer_member_id, total_amount, [(participant_member_id, share_amount)])]
    settlements: [(from_member_id, to_member_id, amount)]
    """
    balances: dict[int, Decimal] = {member_id: ZERO for member_id, _, _ in members}

    for payer_id, total_amount, splits in expenses:
        if payer_id in balances:
            balances[payer_id] += quantize_money(total_amount)
        for participant_id, share_amount in splits:
            if participant_id in balances:
                balances[participant_id] -= quantize_money(share_amount)

    for from_id, to_id, amount in settlements:
        q_amount = quantize_money(amount)
        if from_id in balances:
            balances[from_id] += q_amount
        if to_id in balances:
            balances[to_id] -= q_amount

    return [
        MemberBalance(
            member_id=member_id,
            member_name=member_name,
            is_self=is_self,
            net_balance=quantize_money(balances[member_id]),
        )
        for member_id, member_name, is_self in members
    ]


def compute_settlement_plan(balances: Sequence[MemberBalance]) -> list[SuggestedTransfer]:
    """Generate minimal member-to-member transfers to settle all Net Balances to zero."""
    names = {item.member_id: item.member_name for item in balances}
    creditors: dict[int, Decimal] = {}
    debtors: dict[int, Decimal] = {}

    for item in balances:
        amt = quantize_money(item.net_balance)
        if amt > ZERO:
            creditors[item.member_id] = amt
        elif amt < ZERO:
            debtors[item.member_id] = abs(amt)

    plan: list[SuggestedTransfer] = []

    # Cancel exact-amount creditor/debtor pairs first for tighter minimal transfers
    while creditors and debtors:
        exact_pair: tuple[int, int, Decimal] | None = None
        for debtor_id in sorted(debtors):
            debt_amt = debtors[debtor_id]
            for creditor_id in sorted(creditors):
                if creditors[creditor_id] == debt_amt:
                    exact_pair = (debtor_id, creditor_id, debt_amt)
                    break
            if exact_pair is not None:
                break

        if exact_pair is not None:
            d_id, c_id, amount = exact_pair
            plan.append(
                SuggestedTransfer(
                    from_member_id=d_id,
                    from_member_name=names[d_id],
                    to_member_id=c_id,
                    to_member_name=names[c_id],
                    amount=amount,
                )
            )
            del debtors[d_id]
            del creditors[c_id]
            continue

        # Otherwise greedily match largest creditor with largest debtor
        c_id = min(creditors, key=lambda mid: (-creditors[mid], mid))
        d_id = min(debtors, key=lambda mid: (-debtors[mid], mid))
        transfer_amount = min(creditors[c_id], debtors[d_id])
        plan.append(
            SuggestedTransfer(
                from_member_id=d_id,
                from_member_name=names[d_id],
                to_member_id=c_id,
                to_member_name=names[c_id],
                amount=quantize_money(transfer_amount),
            )
        )

        rem_cred = quantize_money(creditors[c_id] - transfer_amount)
        rem_debt = quantize_money(debtors[d_id] - transfer_amount)
        if rem_cred > ZERO:
            creditors[c_id] = rem_cred
        else:
            del creditors[c_id]
        if rem_debt > ZERO:
            debtors[d_id] = rem_debt
        else:
            del debtors[d_id]

    return plan


def format_settlement_summary(
    *,
    group_name: str,
    currency: str,
    total_spent: Decimal,
    plan: Sequence[SuggestedTransfer],
) -> str:
    """Format a clean Traditional Chinese Settlement Plan summary for messaging apps."""
    lines = [
        f"【{group_name}】分帳結算",
        f"群組總支出：{format_money(total_spent, currency)}",
    ]
    if not plan:
        lines.append("所有成員帳目已結清！")
        return "\n".join(lines)

    lines.append("最少轉帳建議：")
    for item in plan:
        lines.append(
            f"• {item.from_member_name} → {item.to_member_name}："
            f"{format_money(item.amount, currency)}"
        )
    return "\n".join(lines)
