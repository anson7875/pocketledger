"""Pure domain logic for Group Expense splitting and integer-default rounding."""

from collections.abc import Sequence
from dataclasses import dataclass
from decimal import ROUND_CEILING, ROUND_FLOOR, Decimal

from pocketledger.db.models import RoundingMode, SplitMode
from pocketledger.domain.errors import ValidationError
from pocketledger.domain.fx import ONE_RATE, convert_amount, normalize_currency, quantize_rate
from pocketledger.domain.money import CENT, ZERO, quantize_money

HUNDRED = Decimal("100")


@dataclass(frozen=True, slots=True)
class SplitInput:
    """Participant split specification for a Group Expense."""

    member_id: int
    exact_amount: Decimal | None = None
    shares: Decimal | None = None


def _distribute_exact_cents(
    total_amount: Decimal,
    weights: dict[int, Decimal],
    payer_member_id: int,
) -> dict[int, Decimal]:
    total_cents = int((total_amount * HUNDRED).to_integral_exact())
    total_weight = sum(weights.values(), start=ZERO)

    floors: dict[int, int] = {}
    remainders: list[tuple[Decimal, bool, int]] = []
    for member_id, weight in weights.items():
        exact_cents = (Decimal(total_cents) * weight) / total_weight
        floor_cents = int(exact_cents.to_integral_value(rounding=ROUND_FLOOR))
        floors[member_id] = floor_cents
        rem = exact_cents - Decimal(floor_cents)
        remainders.append((rem, member_id != payer_member_id, member_id))

    leftover = total_cents - sum(floors.values())
    remainders.sort(key=lambda item: (-item[0], item[1], item[2]))
    for idx in range(leftover):
        member_id = remainders[idx][2]
        floors[member_id] += 1

    return {
        member_id: (Decimal(cents) * CENT).quantize(CENT) for member_id, cents in floors.items()
    }


def _distribute_integer_largest_remainder(
    total_amount: Decimal,
    weights: dict[int, Decimal],
    payer_member_id: int,
    ordered_member_ids: Sequence[int],
) -> dict[int, Decimal]:
    whole_dollars = int(total_amount.to_integral_value(rounding=ROUND_FLOOR))
    fractional_cents = quantize_money(total_amount - Decimal(whole_dollars))
    total_weight = sum(weights.values(), start=ZERO)

    floors: dict[int, int] = {}
    remainders: list[tuple[Decimal, bool, int]] = []
    for member_id, weight in weights.items():
        exact_dollars = (Decimal(whole_dollars) * weight) / total_weight
        floor_dollars = int(exact_dollars.to_integral_value(rounding=ROUND_FLOOR))
        floors[member_id] = floor_dollars
        rem = exact_dollars - Decimal(floor_dollars)
        remainders.append((rem, member_id != payer_member_id, member_id))

    leftover = whole_dollars - sum(floors.values())
    remainders.sort(key=lambda item: (-item[0], item[1], item[2]))
    for idx in range(leftover):
        member_id = remainders[idx][2]
        floors[member_id] += 1

    result = {member_id: quantize_money(Decimal(dollars)) for member_id, dollars in floors.items()}
    if fractional_cents > ZERO:
        target_id = payer_member_id if payer_member_id in result else ordered_member_ids[0]
        result[target_id] = quantize_money(result[target_id] + fractional_cents)
    return result


def calculate_expense_splits(
    *,
    total_amount: Decimal,
    payer_member_id: int,
    split_mode: SplitMode,
    rounding_mode: RoundingMode,
    participants: Sequence[SplitInput],
) -> dict[int, Decimal]:
    """Compute per-member Expense Split amounts preserving sum == total_amount."""
    q_total = quantize_money(total_amount)
    if q_total <= ZERO:
        raise ValidationError("分帳總金額必須大於 0。")
    if not participants:
        raise ValidationError("請至少選擇一位分帳成員。")

    seen_ids: set[int] = set()
    ordered_ids: list[int] = []
    for p in participants:
        if p.member_id in seen_ids:
            raise ValidationError("分帳成員不可重複。")
        seen_ids.add(p.member_id)
        ordered_ids.append(p.member_id)

    if split_mode == SplitMode.EXACT:
        exact_splits: dict[int, Decimal] = {}
        running_sum = ZERO
        for p in participants:
            if p.exact_amount is None:
                raise ValidationError("指定金額模式必須為每位成員填寫金額。")
            amt = quantize_money(p.exact_amount)
            if amt < ZERO:
                raise ValidationError("成員分攤金額不可小於 0。")
            exact_splits[p.member_id] = amt
            running_sum += amt
        if quantize_money(running_sum) != q_total:
            raise ValidationError("指定金額加總必須等於分帳總金額。")
        return exact_splits

    weights: dict[int, Decimal] = {}
    for p in participants:
        if split_mode == SplitMode.EQUAL:
            weights[p.member_id] = Decimal("1")
        else:
            if p.shares is None:
                raise ValidationError("份數模式必須為每位成員填寫份數。")
            if isinstance(p.shares, float) or isinstance(p.shares, bool):
                raise TypeError("份數不可使用浮點數。")
            w = Decimal(str(p.shares))
            if not w.is_finite() or w <= ZERO:
                raise ValidationError("成員份數必須大於 0。")
            weights[p.member_id] = w

    if rounding_mode == RoundingMode.EXACT_CENT:
        return _distribute_exact_cents(q_total, weights, payer_member_id)

    total_weight = sum(weights.values(), start=ZERO)
    if payer_member_id in weights:
        non_payer_sum = ZERO
        splits: dict[int, Decimal] = {}
        for member_id in ordered_ids:
            if member_id == payer_member_id:
                continue
            raw_share = (q_total * weights[member_id]) / total_weight
            rounded_up = quantize_money(raw_share.to_integral_value(rounding=ROUND_CEILING))
            splits[member_id] = rounded_up
            non_payer_sum += rounded_up
        payer_share = quantize_money(q_total - non_payer_sum)
        if payer_share >= ZERO:
            splits[payer_member_id] = payer_share
            return {member_id: splits[member_id] for member_id in ordered_ids}

    return _distribute_integer_largest_remainder(q_total, weights, payer_member_id, ordered_ids)


@dataclass(frozen=True, slots=True)
class MultiCurrencySplitResult:
    """Resolved multi-currency split output denominated in both currencies."""

    expense_currency: str
    group_currency: str
    total_amount: Decimal
    fx_rate: Decimal
    group_amount: Decimal
    group_splits: dict[int, Decimal]
    original_splits: dict[int, Decimal] | None


def calculate_multi_currency_expense_splits(
    *,
    total_amount: Decimal,
    expense_currency: str,
    group_currency: str,
    payer_member_id: int,
    split_mode: SplitMode,
    rounding_mode: RoundingMode,
    participants: Sequence[SplitInput],
    fx_rate: Decimal | None = None,
    group_amount: Decimal | None = None,
) -> MultiCurrencySplitResult:
    """Compute frozen FX conversion and per-member splits summing to group_amount."""
    norm_exp = normalize_currency(expense_currency)
    norm_group = normalize_currency(group_currency)
    q_total = quantize_money(total_amount)
    if q_total <= ZERO:
        raise ValidationError("分帳總金額必須大於 0。")

    if norm_exp == norm_group:
        if fx_rate is not None:
            try:
                q_rate = quantize_rate(fx_rate)
            except (TypeError, ValueError) as exc:
                raise ValidationError("匯率必須為大於 0 的有效數值。") from exc
            if q_rate != ONE_RATE:
                raise ValidationError("相同貨幣分帳的匯率必須為 1.000000。")
        if group_amount is not None:
            q_group = quantize_money(group_amount)
            if q_group != q_total:
                raise ValidationError("相同貨幣分帳的群組結算金額必須與原始消費金額一致。")
        group_splits = calculate_expense_splits(
            total_amount=q_total,
            payer_member_id=payer_member_id,
            split_mode=split_mode,
            rounding_mode=rounding_mode,
            participants=participants,
        )
        return MultiCurrencySplitResult(
            expense_currency=norm_exp,
            group_currency=norm_group,
            total_amount=q_total,
            fx_rate=ONE_RATE,
            group_amount=q_total,
            group_splits=group_splits,
            original_splits=None,
        )

    original_splits = calculate_expense_splits(
        total_amount=q_total,
        payer_member_id=payer_member_id,
        split_mode=split_mode,
        rounding_mode=rounding_mode,
        participants=participants,
    )

    resolved_fx_rate: Decimal
    resolved_group_amount: Decimal
    if group_amount is not None:
        resolved_group_amount = quantize_money(group_amount)
        if resolved_group_amount <= ZERO:
            raise ValidationError("群組結算金額必須大於 0。")
        try:
            resolved_fx_rate = quantize_rate(resolved_group_amount / q_total)
        except (ValueError, ZeroDivisionError) as exc:
            raise ValidationError("換算後的有效匯率過小，請檢查消費金額與結算金額。") from exc
    else:
        if fx_rate is None:
            raise ValidationError("跨幣別分帳必須提供匯率或群組結算金額。")
        try:
            resolved_fx_rate = quantize_rate(fx_rate)
        except (TypeError, ValueError) as exc:
            raise ValidationError("匯率必須為大於 0 的有效數值。") from exc
        resolved_group_amount = convert_amount(q_total, resolved_fx_rate)
        if resolved_group_amount <= ZERO:
            raise ValidationError("換算後的群組結算金額必須大於 0。")

    if split_mode in (SplitMode.EQUAL, SplitMode.SHARES):
        group_splits = calculate_expense_splits(
            total_amount=resolved_group_amount,
            payer_member_id=payer_member_id,
            split_mode=split_mode,
            rounding_mode=rounding_mode,
            participants=participants,
        )
    else:
        positive_inputs = [
            SplitInput(member_id=p.member_id, shares=original_splits[p.member_id])
            for p in participants
            if original_splits[p.member_id] > ZERO
        ]
        positive_splits = calculate_expense_splits(
            total_amount=resolved_group_amount,
            payer_member_id=payer_member_id,
            split_mode=SplitMode.SHARES,
            rounding_mode=rounding_mode,
            participants=positive_inputs,
        )
        group_splits = {
            p.member_id: (
                positive_splits[p.member_id] if original_splits[p.member_id] > ZERO else ZERO
            )
            for p in participants
        }

    return MultiCurrencySplitResult(
        expense_currency=norm_exp,
        group_currency=norm_group,
        total_amount=q_total,
        fx_rate=resolved_fx_rate,
        group_amount=resolved_group_amount,
        group_splits=group_splits,
        original_splits=original_splits,
    )
