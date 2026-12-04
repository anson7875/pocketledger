"""Server-rendered HTMX PWA routes for the Quick Entry bottom-sheet modal."""

from datetime import date
from pathlib import Path
from typing import Annotated, cast

from fastapi import APIRouter, Depends, Form, Request
from fastapi.responses import HTMLResponse
from fastapi.templating import Jinja2Templates
from markupsafe import escape
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.models import TRANSACTION_TYPE_LABELS, CategoryType, TransactionType
from pocketledger.db.session import get_db
from pocketledger.domain.errors import DomainError
from pocketledger.domain.money import format_money, quantize_money
from pocketledger.services import accounts as account_service
from pocketledger.services import categories as category_service
from pocketledger.services import quick_entry as quick_entry_service
from pocketledger.services import transactions as tx_service

PACKAGE_DIR = Path(__file__).resolve().parent.parent
TEMPLATES_DIR = PACKAGE_DIR / "templates"

templates = Jinja2Templates(directory=str(TEMPLATES_DIR))
router = APIRouter(include_in_schema=False)


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


def _parse_optional_int(raw: str | None) -> int | None:
    if raw is None or not raw.strip():
        return None
    return int(raw.strip())


def _parse_optional_date(raw: str | None) -> date | None:
    if raw is None or not raw.strip():
        return None
    return date.fromisoformat(raw.strip())


def _error_alert_html(message: str) -> HTMLResponse:
    safe_msg = escape(message)
    return HTMLResponse(
        f'<div class="rounded-xl border border-rose-200 bg-rose-50 px-3 py-2 text-xs '
        f"font-medium text-rose-700 dark:border-rose-500/30 dark:bg-rose-950/50 "
        f'dark:text-rose-300" role="alert">{safe_msg}</div>'
    )


@router.get("/partials/quick-entry-modal", response_class=HTMLResponse)
def quick_entry_modal(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Render the Quick Entry bottom-sheet modal fragment."""
    settings = _get_settings(request)
    active_accounts = account_service.list_accounts(db, include_archived=False)
    default_account = next((a for a in active_accounts if a.is_default), None)
    if default_account is None and active_accounts:
        default_account = active_accounts[0]

    expense_categories = category_service.list_categories(
        db, category_type=CategoryType.EXPENSE, include_archived=False
    )
    income_categories = category_service.list_categories(
        db, category_type=CategoryType.INCOME, include_archived=False
    )

    return templates.TemplateResponse(
        request,
        "partials/quick_entry_modal.html",
        context={
            "default_currency": settings.default_currency,
            "active_accounts": active_accounts,
            "default_account_name": default_account.name if default_account else None,
            "expense_categories": expense_categories,
            "income_categories": income_categories,
            "transaction_types": list(TransactionType),
            "transaction_type_labels": TRANSACTION_TYPE_LABELS,
            "today_iso": date.today().isoformat(),
        },
    )


@router.post("/partials/quick-entry-preview", response_class=HTMLResponse)
def quick_entry_preview(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    text: Annotated[str, Form()] = "",
) -> HTMLResponse:
    """Render live parsed preview pills for Quick Entry shorthand."""
    if not text.strip():
        return templates.TemplateResponse(
            request,
            "partials/quick_entry_preview.html",
            context={"preview": None, "preview_error": None},
        )

    try:
        preview = quick_entry_service.preview_quick_entry(db, text)
        preview_error = None
    except DomainError as exc:
        preview = None
        preview_error = str(exc)

    return templates.TemplateResponse(
        request,
        "partials/quick_entry_preview.html",
        context={
            "preview": preview,
            "preview_error": preview_error,
            "transaction_type_labels": TRANSACTION_TYPE_LABELS,
            "format_money": format_money,
        },
    )


@router.post("/quick-entry/submit", response_class=HTMLResponse)
def quick_entry_submit(
    db: Annotated[Session, Depends(get_db)],
    text: Annotated[str, Form()] = "",
    occurred_on: Annotated[str | None, Form()] = None,
) -> HTMLResponse:
    """Create a Transaction from Quick Entry shorthand and trigger page refresh."""
    try:
        parsed_date = _parse_optional_date(occurred_on)
        quick_entry_service.create_quick_entry(db, text, occurred_on=parsed_date)
    except (DomainError, ValueError, TypeError) as exc:
        return _error_alert_html(str(exc))
    return HTMLResponse("", headers={"HX-Refresh": "true"})


@router.post("/quick-entry/form-submit", response_class=HTMLResponse)
def quick_entry_form_submit(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    transaction_type: Annotated[TransactionType, Form()],
    account_id: Annotated[int, Form()],
    amount: Annotated[str, Form()],
    to_account_id: Annotated[str | None, Form()] = None,
    to_amount: Annotated[str | None, Form()] = None,
    category_id: Annotated[str | None, Form()] = None,
    occurred_on: Annotated[str | None, Form()] = None,
    note: Annotated[str, Form()] = "",
) -> HTMLResponse:
    """Create a Transaction from the Quick Entry structured form and refresh."""
    settings = _get_settings(request)
    try:
        parsed_amount = quantize_money(amount)
        parsed_to_amount = (
            quantize_money(to_amount) if to_amount is not None and to_amount.strip() else None
        )
        parsed_to_id = _parse_optional_int(to_account_id)
        parsed_cat_id = _parse_optional_int(category_id)
        parsed_date = _parse_optional_date(occurred_on)
        tx_service.create_transaction(
            db,
            transaction_type=transaction_type,
            account_id=account_id,
            to_account_id=(parsed_to_id if transaction_type == TransactionType.TRANSFER else None),
            to_amount=(parsed_to_amount if transaction_type == TransactionType.TRANSFER else None),
            category_id=(None if transaction_type == TransactionType.TRANSFER else parsed_cat_id),
            amount=parsed_amount,
            occurred_on=parsed_date,
            note=note,
            base_currency=settings.default_currency,
        )
    except (DomainError, ValueError, TypeError) as exc:
        return _error_alert_html(str(exc))
    return HTMLResponse("", headers={"HX-Refresh": "true"})
