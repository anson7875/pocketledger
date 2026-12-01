"""Pure domain parser for single-line Quick Entry shorthand syntax."""

import re
from dataclasses import dataclass
from decimal import Decimal

from pocketledger.db.models import TransactionType
from pocketledger.domain.errors import ValidationError
from pocketledger.domain.money import ZERO, quantize_money

_AMOUNT_RE = re.compile(
    r"^(?P<sign>[+-])?(?:HK\$|\$)?(?P<num>(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?)$",
    re.IGNORECASE,
)


@dataclass(frozen=True, slots=True)
class ParsedQuickEntry:
    """Structured result parsed from a Quick Entry shorthand string."""

    transaction_type: TransactionType
    amount: Decimal
    note: str
    category_name: str | None
    account_name: str | None


def parse_quick_entry_text(raw_text: str) -> ParsedQuickEntry:
    """Parse shorthand such as '晚餐 240 #餐飲 @現金' or '+薪水 18000 #薪資 @銀行'."""
    cleaned = raw_text.strip()
    if not cleaned:
        raise ValidationError("請輸入記帳內容（例如：晚餐 240 #餐飲 @現金）。")

    tx_type = TransactionType.EXPENSE
    if cleaned.startswith("+"):
        tx_type = TransactionType.INCOME
        cleaned = cleaned[1:].strip()
        if not cleaned:
            raise ValidationError("找不到有效金額，請輸入金額（例如：+薪水 18000 #薪資）。")

    tokens = cleaned.split()
    amount: Decimal | None = None
    category_name: str | None = None
    account_name: str | None = None
    note_tokens: list[str] = []

    for token in tokens:
        if token.startswith("#"):
            tag = token[1:].strip()
            if not tag:
                raise ValidationError("分類標籤 # 後方不可為空。")
            if category_name is not None:
                raise ValidationError("單筆快捷記帳只能指定一個 #分類。")
            category_name = tag
            continue

        if token.startswith("@"):
            acct = token[1:].strip()
            if not acct:
                raise ValidationError("帳戶標籤 @ 後方不可為空。")
            if account_name is not None:
                raise ValidationError("單筆快捷記帳只能指定一個 @帳戶。")
            account_name = acct
            continue

        match = _AMOUNT_RE.match(token)
        if match is not None:
            if amount is not None:
                raise ValidationError("偵測到多個金額，請保留單一金額數值。")
            sign = match.group("sign")
            if sign == "+":
                tx_type = TransactionType.INCOME
            elif sign == "-":
                raise ValidationError("金額必須大於 0。")
            numeric_text = match.group("num").replace(",", "")
            parsed_amount = quantize_money(numeric_text)
            if parsed_amount <= ZERO:
                raise ValidationError("金額必須大於 0。")
            amount = parsed_amount
            continue

        note_tokens.append(token)

    if amount is None:
        raise ValidationError("找不到有效金額，請輸入金額（例如：晚餐 240 #餐飲）。")

    note = " ".join(note_tokens).strip()
    if len(note) > 200:
        raise ValidationError("備註不可超過 200 個字元。")

    return ParsedQuickEntry(
        transaction_type=tx_type,
        amount=amount,
        note=note,
        category_name=category_name,
        account_name=account_name,
    )
