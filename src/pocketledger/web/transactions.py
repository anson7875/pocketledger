"""Server-rendered HTMX PWA routes for Monthly Overview and Transactions."""

from datetime import date
from pathlib import Path
from typing import Annotated, cast

from fastapi import APIRouter, Depends, Form, Query, Request, status
from fastapi.responses import HTMLResponse, RedirectResponse
from fastapi.templating import Jinja2Templates
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.models import (
    TRANSACTION_TYPE_LABELS,
    CategoryType,
    TransactionType,
)
from pocketledger.db.session import get_db
from pocketledger.domain.errors import DomainError
from pocketledger.domain.money import format_money, quantize_money
from pocketledger.domain.overview import format_month_key, parse_month_param, shift_month
from pocketledger.services import accounts as account_service
from pocketledger.services import budget as budget_service
from pocketledger.services import categories as category_service
from pocketledger.services import transactions as tx_service
from pocketledger.services.overview import get_monthly_overview
from pocketledger.services.recurring import process_due_recurring_rules
from pocketledger.web.formatting import format_money_html
from pocketledger.web.icons import category_icon_badge_classes, render_category_icon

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


def _parse_optional_tx_type(raw: str | None) -> TransactionType | None:
    if raw is None or not raw.strip():
        return None
    return TransactionType(raw.strip())


def _parse_optional_date(raw: str | None) -> date | None:
    if raw is None or not raw.strip():
        return None
    return date.fromisoformat(raw.strip())


def _transactions_context(
    db: Session,
    settings: Settings,
    *,
    month: str | None = None,
    transaction_type: str | None = None,
    category_id: str | None = None,
    account_id: str | None = None,
    flash_message: str | None = None,
    flash_error: str | None = None,
) -> dict[str, object]:
    year, month_num = parse_month_param(month)
    month_key = format_month_key(year, month_num)
    parsed_type = _parse_optional_tx_type(transaction_type)
    parsed_cat_id = _parse_optional_int(category_id)
    parsed_acct_id = _parse_optional_int(account_id)

    active_accounts = account_service.list_accounts(db, include_archived=False)
    expense_categories = category_service.list_categories(
        db, category_type=CategoryType.EXPENSE, include_archived=False
    )
    income_categories = category_service.list_categories(
        db, category_type=CategoryType.INCOME, include_archived=False
    )
    all_categories = [*expense_categories, *income_categories]

    transactions = tx_service.list_transactions(
        db,
        month=month_key,
        transaction_type=parsed_type,
        category_id=parsed_cat_id,
        account_id=parsed_acct_id,
    )

    return {
        "default_currency": settings.default_currency,
        "selected_month": month_key,
        "prev_month": shift_month(year, month_num, -1),
        "next_month": shift_month(year, month_num, 1),
        "selected_type": parsed_type.value if parsed_type else "",
        "selected_category_id": parsed_cat_id,
        "selected_account_id": parsed_acct_id,
        "active_accounts": active_accounts,
        "expense_categories": expense_categories,
        "income_categories": income_categories,
        "all_categories": all_categories,
        "transactions": transactions,
        "transaction_types": list(TransactionType),
        "transaction_type_labels": TRANSACTION_TYPE_LABELS,
        "format_money": format_money,
        "render_category_icon": render_category_icon,
        "category_icon_badge_classes": category_icon_badge_classes,
        "today_iso": date.today().isoformat(),
        "tx_flash_message": flash_message,
        "tx_flash_error": flash_error,
    }


@router.get("/", response_class=HTMLResponse)
def overview_page(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    month: Annotated[str | None, Query()] = None,
) -> HTMLResponse:
    """Render the Monthly Overview PWA tab with live Account total and monthly stats."""
    settings = _get_settings(request)
    process_due_recurring_rules(db)
    try:
        overview = get_monthly_overview(db, month=month, currency=settings.default_currency)
        flash_error: str | None = None
    except DomainError as exc:
        overview = get_monthly_overview(db, month=None, currency=settings.default_currency)
        flash_error = str(exc)

    return templates.TemplateResponse(
        request,
        "overview.html",
        context={
            "active_tab": "overview",
            "page_title": "本月總覽",
            "default_currency": settings.default_currency,
            "overview": overview,
            "transaction_type_labels": TRANSACTION_TYPE_LABELS,
            "format_money": format_money,
            "format_masked_money": format_money_html,
            "render_category_icon": render_category_icon,
            "category_icon_badge_classes": category_icon_badge_classes,
            "overview_flash_error": flash_error,
        },
    )


@router.get("/transactions", response_class=HTMLResponse)
def transactions_page(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    month: Annotated[str | None, Query()] = None,
    transaction_type: Annotated[str | None, Query()] = None,
    category_id: Annotated[str | None, Query()] = None,
    account_id: Annotated[str | None, Query()] = None,
) -> HTMLResponse:
    """Render the Transactions browser PWA tab."""
    settings = _get_settings(request)
    process_due_recurring_rules(db)
    context: dict[str, object] = {
        "active_tab": "transactions",
        "page_title": "交易紀錄",
        **_transactions_context(
            db,
            settings,
            month=month,
            transaction_type=transaction_type,
            category_id=category_id,
            account_id=account_id,
        ),
    }
    return templates.TemplateResponse(request, "transactions.html", context=context)


@router.get("/transactions/panel", response_class=HTMLResponse)
def transactions_panel_partial(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    month: Annotated[str | None, Query()] = None,
    transaction_type: Annotated[str | None, Query()] = None,
    category_id: Annotated[str | None, Query()] = None,
    account_id: Annotated[str | None, Query()] = None,
) -> HTMLResponse:
    """Render the filtered Transactions HTMX fragment."""
    settings = _get_settings(request)
    return templates.TemplateResponse(
        request,
        "partials/transactions_panel.html",
        context=_transactions_context(
            db,
            settings,
            month=month,
            transaction_type=transaction_type,
            category_id=category_id,
            account_id=account_id,
        ),
    )


@router.post("/transactions/create", response_class=HTMLResponse)
def create_transaction_action(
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
    filter_month: Annotated[str | None, Form()] = None,
    filter_type: Annotated[str | None, Form()] = None,
    filter_category_id: Annotated[str | None, Form()] = None,
    filter_account_id: Annotated[str | None, Form()] = None,
) -> HTMLResponse:
    """Handle HTMX Transaction creation."""
    settings = _get_settings(request)
    try:
        parsed_amount = quantize_money(amount)
        parsed_to_amount = (
            quantize_money(to_amount) if to_amount is not None and to_amount.strip() else None
        )
        parsed_to_id = _parse_optional_int(to_account_id)
        parsed_cat_id = _parse_optional_int(category_id)
        parsed_date = _parse_optional_date(occurred_on)
        created = tx_service.create_transaction(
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
        msg = f"已新增{TRANSACTION_TYPE_LABELS[created.transaction_type]}紀錄。"
        err = None
    except (DomainError, ValueError, TypeError) as exc:
        msg = None
        err = str(exc)

    return templates.TemplateResponse(
        request,
        "partials/transactions_panel.html",
        context=_transactions_context(
            db,
            settings,
            month=filter_month,
            transaction_type=filter_type,
            category_id=filter_category_id,
            account_id=filter_account_id,
            flash_message=msg,
            flash_error=err,
        ),
    )


@router.post("/transactions/{transaction_id}/edit", response_class=HTMLResponse)
def edit_transaction_action(
    transaction_id: int,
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
    filter_month: Annotated[str | None, Form()] = None,
    filter_type: Annotated[str | None, Form()] = None,
    filter_category_id: Annotated[str | None, Form()] = None,
    filter_account_id: Annotated[str | None, Form()] = None,
) -> HTMLResponse:
    """Handle HTMX Transaction inline edit."""
    settings = _get_settings(request)
    try:
        parsed_amount = quantize_money(amount)
        parsed_to_amount = (
            quantize_money(to_amount) if to_amount is not None and to_amount.strip() else None
        )
        parsed_to_id = _parse_optional_int(to_account_id)
        parsed_cat_id = _parse_optional_int(category_id)
        parsed_date = _parse_optional_date(occurred_on)
        tx_service.update_transaction(
            db,
            transaction_id,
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
        msg = "已更新交易紀錄。"
        err = None
    except (DomainError, ValueError, TypeError) as exc:
        msg = None
        err = str(exc)

    return templates.TemplateResponse(
        request,
        "partials/transactions_panel.html",
        context=_transactions_context(
            db,
            settings,
            month=filter_month,
            transaction_type=filter_type,
            category_id=filter_category_id,
            account_id=filter_account_id,
            flash_message=msg,
            flash_error=err,
        ),
    )


@router.post("/transactions/{transaction_id}/delete", response_class=HTMLResponse)
def delete_transaction_action(
    transaction_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    filter_month: Annotated[str | None, Form()] = None,
    filter_type: Annotated[str | None, Form()] = None,
    filter_category_id: Annotated[str | None, Form()] = None,
    filter_account_id: Annotated[str | None, Form()] = None,
) -> HTMLResponse:
    """Handle HTMX Transaction deletion."""
    settings = _get_settings(request)
    try:
        tx_service.delete_transaction(db, transaction_id)
        msg = "已刪除交易紀錄。"
        err = None
    except DomainError as exc:
        msg = None
        err = str(exc)

    return templates.TemplateResponse(
        request,
        "partials/transactions_panel.html",
        context=_transactions_context(
            db,
            settings,
            month=filter_month,
            transaction_type=filter_type,
            category_id=filter_category_id,
            account_id=filter_account_id,
            flash_message=msg,
            flash_error=err,
        ),
    )


@router.post("/overview/budget", response_model=None)
def update_overview_budget_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    amount: Annotated[str, Form()],
    month: Annotated[str | None, Form()] = None,
) -> HTMLResponse | RedirectResponse:
    """Set Monthly Budget from the Monthly Overview page."""
    settings = _get_settings(request)
    try:
        parsed_amount = quantize_money(amount)
        budget_service.set_monthly_budget(db, parsed_amount)
    except (DomainError, ValueError, TypeError) as exc:
        overview = get_monthly_overview(db, month=month, currency=settings.default_currency)
        return templates.TemplateResponse(
            request,
            "overview.html",
            context={
                "active_tab": "overview",
                "page_title": "本月總覽",
                "default_currency": settings.default_currency,
                "overview": overview,
                "transaction_type_labels": TRANSACTION_TYPE_LABELS,
                "format_money": format_money,
                "format_masked_money": format_money_html,
                "render_category_icon": render_category_icon,
                "category_icon_badge_classes": category_icon_badge_classes,
                "overview_flash_error": str(exc),
            },
        )
    target = f"/?month={month}" if month and month.strip() else "/"
    return RedirectResponse(url=target, status_code=status.HTTP_303_SEE_OTHER)


@router.post("/overview/budget/clear")
def clear_overview_budget_action(
    db: Annotated[Session, Depends(get_db)],
    month: Annotated[str | None, Form()] = None,
) -> RedirectResponse:
    """Clear Monthly Budget from the Monthly Overview page."""
    budget_service.clear_monthly_budget(db)
    target = f"/?month={month}" if month and month.strip() else "/"
    return RedirectResponse(url=target, status_code=status.HTTP_303_SEE_OTHER)
