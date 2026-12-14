"""Server-rendered HTMX PWA routes for offline Receipt Scanning and Confirmation."""

from datetime import date
from pathlib import Path
from typing import Annotated, cast
from urllib.parse import urlencode

from fastapi import (
    APIRouter,
    Depends,
    File,
    Form,
    Query,
    Request,
    UploadFile,
    status,
)
from fastapi.responses import HTMLResponse, RedirectResponse
from fastapi.templating import Jinja2Templates
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.models import CategoryType
from pocketledger.db.session import get_db
from pocketledger.domain.errors import DomainError
from pocketledger.domain.fx import SUPPORTED_CURRENCIES
from pocketledger.domain.money import format_money, quantize_money
from pocketledger.ocr import MAX_RECEIPT_IMAGE_BYTES, OcrEngine, get_default_ocr_engine
from pocketledger.services import accounts as account_service
from pocketledger.services import categories as category_service
from pocketledger.services import fx as fx_service
from pocketledger.services import groups as group_service
from pocketledger.services import receipts as receipt_service

PACKAGE_DIR = Path(__file__).resolve().parent.parent
TEMPLATES_DIR = PACKAGE_DIR / "templates"

templates = Jinja2Templates(directory=str(TEMPLATES_DIR))
router = APIRouter(include_in_schema=False)


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


def _get_ocr_engine(request: Request) -> OcrEngine:
    custom = getattr(request.app.state, "ocr_engine", None)
    if custom is not None:
        return cast(OcrEngine, custom)
    return get_default_ocr_engine()


def _parse_optional_date(raw: str | None) -> date | None:
    if raw is None or not raw.strip():
        return None
    return date.fromisoformat(raw.strip())


def _build_fx_rates_to_base(db: Session, *, base_currency: str) -> dict[str, str]:
    fx_service.seed_default_exchange_rates(db, base_currency=base_currency)
    rates: dict[str, str] = {}
    for code, _ in SUPPORTED_CURRENCIES:
        try:
            rate = fx_service.resolve_rate(
                db,
                from_currency=code,
                to_currency=base_currency,
            )
            rates[code] = str(rate)
        except DomainError:
            continue
    return rates


def _preview_context(
    db: Session,
    settings: Settings,
    *,
    preview: receipt_service.ReceiptScanPreview | None = None,
    saved_tx: object | None = None,
    scan_error: str | None = None,
) -> dict[str, object]:
    active_accounts = account_service.list_accounts(db, include_archived=False)
    expense_categories = category_service.list_categories(
        db, category_type=CategoryType.EXPENSE, include_archived=False
    )
    split_groups = group_service.list_groups(db)
    fx_rates_to_base = _build_fx_rates_to_base(
        db,
        base_currency=settings.default_currency,
    )
    account_currencies = {str(acc.id): acc.currency for acc in active_accounts}
    return {
        "default_currency": settings.default_currency,
        "supported_currencies": SUPPORTED_CURRENCIES,
        "fx_rates_to_base": fx_rates_to_base,
        "account_currencies": account_currencies,
        "format_money": format_money,
        "today_iso": date.today().isoformat(),
        "active_accounts": active_accounts,
        "expense_categories": expense_categories,
        "split_groups": split_groups,
        "preview": preview,
        "saved_tx": saved_tx,
        "scan_error": scan_error,
    }


@router.get("/receipts/scan", response_class=HTMLResponse)
def receipt_scan_page(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Render the Mobile-first offline Receipt Scanner page."""
    settings = _get_settings(request)
    return templates.TemplateResponse(
        request,
        "receipt_scan.html",
        context={
            "active_tab": "transactions",
            "page_title": "掃描收據",
            **_preview_context(db, settings),
        },
    )


@router.post("/receipts/scan", response_class=HTMLResponse)
async def scan_receipt_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    image: Annotated[UploadFile | None, File()] = None,
    text: Annotated[str | None, Form()] = None,
) -> HTMLResponse:
    """Run in-memory offline OCR or pasted text parsing and render editable preview."""
    settings = _get_settings(request)
    try:
        if image is not None and image.filename:
            raw_bytes = await image.read(MAX_RECEIPT_IMAGE_BYTES + 1)
            if len(raw_bytes) > MAX_RECEIPT_IMAGE_BYTES:
                raise DomainError("收據影像檔案過大（上限 10 MB）。")
            preview = receipt_service.scan_receipt_image(
                db,
                raw_bytes,
                currency=settings.default_currency,
                base_currency=settings.default_currency,
                ocr_engine=_get_ocr_engine(request),
            )
        elif text is not None and text.strip():
            preview = receipt_service.scan_receipt_text(
                db,
                text,
                currency=settings.default_currency,
                base_currency=settings.default_currency,
            )
        else:
            raise DomainError("請先拍照／選擇收據圖片，或貼上收據文字內容。")
    except DomainError as exc:
        return templates.TemplateResponse(
            request,
            "partials/receipt_preview_card.html",
            context=_preview_context(db, settings, scan_error=str(exc)),
        )

    return templates.TemplateResponse(
        request,
        "partials/receipt_preview_card.html",
        context=_preview_context(db, settings, preview=preview),
    )


@router.post("/receipts/confirm", response_class=HTMLResponse)
def confirm_receipt_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    account_id: Annotated[int, Form()],
    category_id: Annotated[int, Form()],
    amount: Annotated[str, Form()],
    occurred_on: Annotated[str | None, Form()] = None,
    note: Annotated[str, Form()] = "",
    receipt_fingerprint: Annotated[str | None, Form()] = None,
    receipt_currency: Annotated[str | None, Form()] = None,
    convert_to_account_currency: Annotated[bool, Form()] = False,
    convert_mode_submitted: Annotated[str | None, Form()] = None,
) -> HTMLResponse:
    """Save a reviewed Receipt Scan as a personal Expense Transaction."""
    settings = _get_settings(request)
    should_convert = convert_to_account_currency if convert_mode_submitted else True
    try:
        parsed_amount = quantize_money(amount)
        parsed_date = _parse_optional_date(occurred_on)
        created = receipt_service.confirm_receipt_expense(
            db,
            account_id=account_id,
            category_id=category_id,
            amount=parsed_amount,
            occurred_on=parsed_date,
            note=note,
            receipt_fingerprint=receipt_fingerprint,
            receipt_currency=receipt_currency,
            convert_to_account_currency=should_convert,
            base_currency=settings.default_currency,
        )
    except (DomainError, ValueError, TypeError) as exc:
        return templates.TemplateResponse(
            request,
            "partials/receipt_preview_card.html",
            context=_preview_context(db, settings, scan_error=str(exc)),
        )

    return templates.TemplateResponse(
        request,
        "partials/receipt_preview_card.html",
        context=_preview_context(db, settings, saved_tx=created),
    )


@router.get("/receipts/to-group")
def receipt_to_group_redirect(
    group_id: Annotated[int, Query()],
    amount: Annotated[str, Query()] = "",
    note: Annotated[str, Query()] = "",
    occurred_on: Annotated[str, Query()] = "",
    currency: Annotated[str, Query()] = "",
) -> RedirectResponse:
    """Redirect scanned receipt details to pre-fill a Split Group Expense form."""
    params: dict[str, str] = {
        "prefill_desc": note.strip()[:200],
        "prefill_amount": amount.strip(),
        "prefill_date": occurred_on.strip(),
    }
    if currency.strip():
        params["prefill_currency"] = currency.strip().upper()[:3]
    query = urlencode(params)
    return RedirectResponse(
        url=f"/groups/{group_id}?{query}",
        status_code=status.HTTP_303_SEE_OTHER,
    )
