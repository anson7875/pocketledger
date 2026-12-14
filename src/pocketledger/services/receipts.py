"""Application service layer for offline receipt scanning, duplicate check, and confirm."""

from collections.abc import Sequence
from dataclasses import dataclass
from datetime import date
from decimal import Decimal

from sqlalchemy import select
from sqlalchemy.orm import Session

from pocketledger.db.models import Account, Transaction, TransactionType
from pocketledger.domain.errors import DomainError, ValidationError
from pocketledger.domain.fx import ONE_RATE, convert_amount, normalize_currency
from pocketledger.domain.money import format_money, quantize_money
from pocketledger.domain.receipts import ReceiptLineItem, parse_receipt_text
from pocketledger.ocr import OcrEngine, get_default_ocr_engine
from pocketledger.services import fx as fx_service
from pocketledger.services import transactions as tx_service
from pocketledger.services.receipt_rules import suggest_category_for_receipt


@dataclass(frozen=True, slots=True)
class DuplicateMatchView:
    """Summary of an existing Transaction sharing the same Receipt Fingerprint."""

    transaction_id: int
    occurred_on: date
    amount: Decimal
    currency: str
    note: str
    account_name: str


@dataclass(frozen=True, slots=True)
class ReceiptScanPreview:
    """Preview returned after scanning receipt image bytes or pasted text."""

    merchant: str | None
    occurred_on: date
    total_amount: Decimal | None
    currency: str
    items: tuple[ReceiptLineItem, ...]
    reference_no: str | None
    masked_text: str
    fingerprint: str | None
    suggested_note: str
    suggested_account_id: int | None
    suggested_category_id: int | None
    suggested_category_name: str | None
    matched_keyword: str | None
    duplicate_match: DuplicateMatchView | None
    base_currency: str = "HKD"
    fx_rate: Decimal | None = None
    converted_base_amount: Decimal | None = None
    total_is_estimated: bool = False


def _find_duplicate_match(db: Session, fingerprint: str | None) -> DuplicateMatchView | None:
    if not fingerprint:
        return None
    existing = (
        db.execute(
            select(Transaction)
            .where(Transaction.receipt_fingerprint == fingerprint)
            .order_by(Transaction.occurred_on.desc(), Transaction.id.desc())
        )
        .scalars()
        .first()
    )
    if existing is None:
        return None
    account = db.get(Account, existing.account_id)
    return DuplicateMatchView(
        transaction_id=existing.id,
        occurred_on=existing.occurred_on,
        amount=existing.amount,
        currency=existing.currency,
        note=existing.note,
        account_name=account.name if account is not None else "",
    )


def scan_receipt_text(
    db: Session,
    raw_text: str | Sequence[str],
    *,
    currency: str = "HKD",
    base_currency: str = "HKD",
) -> ReceiptScanPreview:
    """Parse pasted text or OCR lines into a reviewable ReceiptScanPreview."""
    parsed = parse_receipt_text(raw_text, currency=currency)
    if not parsed.masked_text.strip():
        raise ValidationError("收據內容不可為空。")

    norm_base = normalize_currency(base_currency)
    resolved_date = parsed.occurred_on or date.today()

    fx_rate: Decimal | None
    if parsed.currency == norm_base:
        fx_rate = ONE_RATE
    else:
        try:
            fx_service.seed_default_exchange_rates(db, base_currency=norm_base)
            fx_rate = fx_service.resolve_rate(
                db,
                from_currency=parsed.currency,
                to_currency=norm_base,
                as_of_date=resolved_date,
            )
        except DomainError:
            fx_rate = None

    converted_base_amount = (
        convert_amount(parsed.total_amount, fx_rate)
        if parsed.total_amount is not None and fx_rate is not None
        else None
    )

    cat_id, cat_name, matched_kw = suggest_category_for_receipt(
        db,
        merchant=parsed.merchant,
        text=parsed.masked_text,
    )
    matching_currency_account = (
        db.execute(
            select(Account)
            .where(Account.is_archived.is_(False), Account.currency == parsed.currency)
            .order_by(Account.is_default.desc(), Account.id.asc())
        )
        .scalars()
        .first()
    )
    default_account = matching_currency_account or (
        db.execute(
            select(Account)
            .where(Account.is_archived.is_(False))
            .order_by(Account.is_default.desc(), Account.id.asc())
        )
        .scalars()
        .first()
    )
    duplicate = _find_duplicate_match(db, parsed.fingerprint)

    return ReceiptScanPreview(
        merchant=parsed.merchant,
        occurred_on=resolved_date,
        total_amount=parsed.total_amount,
        currency=parsed.currency,
        items=parsed.items,
        reference_no=parsed.reference_no,
        masked_text=parsed.masked_text,
        fingerprint=parsed.fingerprint,
        suggested_note=parsed.suggested_note,
        suggested_account_id=default_account.id if default_account is not None else None,
        suggested_category_id=cat_id,
        suggested_category_name=cat_name,
        matched_keyword=matched_kw,
        duplicate_match=duplicate,
        base_currency=norm_base,
        fx_rate=fx_rate,
        converted_base_amount=converted_base_amount,
        total_is_estimated=parsed.total_is_estimated,
    )


def scan_receipt_image(
    db: Session,
    image_bytes: bytes,
    *,
    currency: str = "HKD",
    base_currency: str = "HKD",
    ocr_engine: OcrEngine | None = None,
) -> ReceiptScanPreview:
    """Run in-memory offline OCR on image_bytes (zero disk retention) and return scan preview."""
    engine = ocr_engine or get_default_ocr_engine()
    lines = engine.extract_text_lines(image_bytes)
    if not lines:
        raise ValidationError("未能從圖片辨識出清晰文字，請重新拍攝或改用貼上文字模式。")
    return scan_receipt_text(db, lines, currency=currency, base_currency=base_currency)


def confirm_receipt_expense(
    db: Session,
    *,
    account_id: int,
    category_id: int,
    amount: Decimal,
    occurred_on: date | None = None,
    note: str = "",
    receipt_fingerprint: str | None = None,
    receipt_currency: str | None = None,
    convert_to_account_currency: bool = True,
    base_currency: str = "HKD",
) -> tx_service.TransactionView:
    """Confirm and save a scanned receipt as a personal Expense Transaction."""
    cleaned_fp = receipt_fingerprint.strip() if receipt_fingerprint else None
    if cleaned_fp is not None and len(cleaned_fp) > 64:
        raise ValidationError("收據指紋格式無效。")

    norm_base = normalize_currency(base_currency)
    q_amount = quantize_money(amount)
    final_amount = q_amount
    final_note = note.strip()

    if receipt_currency and receipt_currency.strip() and convert_to_account_currency:
        norm_rec_cur = normalize_currency(receipt_currency)
        account = db.get(Account, account_id)
        if account is not None and norm_rec_cur != account.currency:
            fx_service.seed_default_exchange_rates(db, base_currency=norm_base)
            rate = fx_service.resolve_rate(
                db,
                from_currency=norm_rec_cur,
                to_currency=account.currency,
                as_of_date=occurred_on or date.today(),
            )
            final_amount = convert_amount(q_amount, rate)
            if norm_rec_cur not in final_note.upper():
                suffix = f" ({format_money(q_amount, norm_rec_cur)})"
                if final_note:
                    max_base_len = max(0, 200 - len(suffix))
                    final_note = f"{final_note[:max_base_len].rstrip()}{suffix}"
                else:
                    final_note = suffix.lstrip()[:200]

    return tx_service.create_transaction(
        db,
        transaction_type=TransactionType.EXPENSE,
        account_id=account_id,
        category_id=category_id,
        amount=final_amount,
        occurred_on=occurred_on,
        note=final_note,
        receipt_fingerprint=cleaned_fp,
        base_currency=norm_base,
    )
