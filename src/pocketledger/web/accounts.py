"""Server-rendered HTMX PWA routes for Accounts and Categories management."""

from pathlib import Path
from typing import Annotated, cast

from fastapi import APIRouter, Depends, Form, Request
from fastapi.responses import HTMLResponse
from fastapi.templating import Jinja2Templates
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.models import (
    ACCOUNT_TYPE_LABELS,
    CATEGORY_TYPE_LABELS,
    AccountType,
    CategoryType,
)
from pocketledger.db.session import get_db
from pocketledger.domain.errors import DomainError
from pocketledger.domain.money import ZERO, format_money, quantize_money
from pocketledger.services import accounts as account_service
from pocketledger.services import categories as category_service
from pocketledger.services import demo as demo_service

PACKAGE_DIR = Path(__file__).resolve().parent.parent
TEMPLATES_DIR = PACKAGE_DIR / "templates"

templates = Jinja2Templates(directory=str(TEMPLATES_DIR))
router = APIRouter(include_in_schema=False)


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


def _accounts_context(
    db: Session,
    settings: Settings,
    *,
    flash_message: str | None = None,
    flash_error: str | None = None,
) -> dict[str, object]:
    all_accounts = account_service.list_accounts(db, include_archived=True)
    active_accounts = [item for item in all_accounts if not item.is_archived]
    archived_accounts = [item for item in all_accounts if item.is_archived]
    total_balance = sum((item.balance for item in active_accounts), start=ZERO)
    return {
        "active_accounts": active_accounts,
        "archived_accounts": archived_accounts,
        "total_balance": total_balance,
        "total_balance_display": format_money(total_balance, settings.default_currency),
        "default_currency": settings.default_currency,
        "account_types": list(AccountType),
        "account_type_labels": ACCOUNT_TYPE_LABELS,
        "format_money": format_money,
        "account_flash_message": flash_message,
        "account_flash_error": flash_error,
    }


def _categories_context(
    db: Session,
    *,
    flash_message: str | None = None,
    flash_error: str | None = None,
) -> dict[str, object]:
    all_categories = category_service.list_categories(db, include_archived=True)
    expense_categories = [
        item
        for item in all_categories
        if not item.is_archived and item.category_type == CategoryType.EXPENSE.value
    ]
    income_categories = [
        item
        for item in all_categories
        if not item.is_archived and item.category_type == CategoryType.INCOME.value
    ]
    archived_categories = [item for item in all_categories if item.is_archived]
    return {
        "expense_categories": expense_categories,
        "income_categories": income_categories,
        "archived_categories": archived_categories,
        "category_types": list(CategoryType),
        "category_type_labels": CATEGORY_TYPE_LABELS,
        "category_flash_message": flash_message,
        "category_flash_error": flash_error,
    }


@router.get("/accounts", response_class=HTMLResponse)
def accounts_page(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Render the Accounts and Categories management PWA tab."""
    settings = _get_settings(request)
    context: dict[str, object] = {
        "active_tab": "accounts",
        "page_title": "帳戶與設定",
        **_accounts_context(db, settings),
        **_categories_context(db),
        "demo_flash_message": None,
        "demo_flash_error": None,
    }
    return templates.TemplateResponse(request, "accounts.html", context=context)


def _render_accounts_panel(
    request: Request,
    db: Session,
    *,
    flash_message: str | None = None,
    flash_error: str | None = None,
) -> HTMLResponse:
    settings = _get_settings(request)
    return templates.TemplateResponse(
        request,
        "partials/accounts_panel.html",
        context=_accounts_context(
            db, settings, flash_message=flash_message, flash_error=flash_error
        ),
    )


def _render_categories_panel(
    request: Request,
    db: Session,
    *,
    flash_message: str | None = None,
    flash_error: str | None = None,
) -> HTMLResponse:
    return templates.TemplateResponse(
        request,
        "partials/categories_panel.html",
        context=_categories_context(db, flash_message=flash_message, flash_error=flash_error),
    )


@router.post("/accounts/create", response_class=HTMLResponse)
def create_account_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    name: Annotated[str, Form()],
    account_type: Annotated[AccountType, Form()],
    initial_balance: Annotated[str, Form()] = "0",
    is_default: Annotated[bool, Form()] = False,
) -> HTMLResponse:
    """Handle HTMX Account creation."""
    settings = _get_settings(request)
    try:
        parsed_balance = quantize_money(initial_balance or "0")
        created = account_service.create_account(
            db,
            name=name,
            account_type=account_type,
            initial_balance=parsed_balance,
            currency=settings.default_currency,
            is_default=is_default,
        )
    except (DomainError, ValueError, TypeError) as exc:
        return _render_accounts_panel(request, db, flash_error=str(exc))
    return _render_accounts_panel(request, db, flash_message=f"已新增帳戶「{created.name}」。")


@router.post("/accounts/{account_id}/edit", response_class=HTMLResponse)
def edit_account_action(
    account_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    name: Annotated[str, Form()],
    account_type: Annotated[AccountType, Form()],
    initial_balance: Annotated[str, Form()],
) -> HTMLResponse:
    """Handle HTMX Account edit."""
    try:
        parsed_balance = quantize_money(initial_balance)
        updated = account_service.update_account(
            db,
            account_id,
            name=name,
            account_type=account_type,
            initial_balance=parsed_balance,
        )
    except (DomainError, ValueError, TypeError) as exc:
        return _render_accounts_panel(request, db, flash_error=str(exc))
    return _render_accounts_panel(request, db, flash_message=f"已更新帳戶「{updated.name}」。")


@router.post("/accounts/{account_id}/default", response_class=HTMLResponse)
def set_default_account_action(
    account_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX default Account selection."""
    try:
        updated = account_service.update_account(db, account_id, is_default=True)
    except DomainError as exc:
        return _render_accounts_panel(request, db, flash_error=str(exc))
    return _render_accounts_panel(
        request, db, flash_message=f"已將「{updated.name}」設為預設帳戶。"
    )


@router.post("/accounts/{account_id}/archive", response_class=HTMLResponse)
def archive_account_action(
    account_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Account archive."""
    try:
        updated = account_service.archive_account(db, account_id)
    except DomainError as exc:
        return _render_accounts_panel(request, db, flash_error=str(exc))
    return _render_accounts_panel(request, db, flash_message=f"已封存帳戶「{updated.name}」。")


@router.post("/accounts/{account_id}/unarchive", response_class=HTMLResponse)
def unarchive_account_action(
    account_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Account unarchive."""
    try:
        updated = account_service.unarchive_account(db, account_id)
    except DomainError as exc:
        return _render_accounts_panel(request, db, flash_error=str(exc))
    return _render_accounts_panel(request, db, flash_message=f"已恢復帳戶「{updated.name}」。")


@router.post("/accounts/{account_id}/delete", response_class=HTMLResponse)
def delete_account_action(
    account_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Account hard-delete with archive protection feedback."""
    try:
        account_service.delete_account(db, account_id)
    except DomainError as exc:
        return _render_accounts_panel(request, db, flash_error=str(exc))
    return _render_accounts_panel(request, db, flash_message="已刪除帳戶。")


@router.post("/categories/create", response_class=HTMLResponse)
def create_category_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    name: Annotated[str, Form()],
    category_type: Annotated[CategoryType, Form()],
) -> HTMLResponse:
    """Handle HTMX Category creation."""
    try:
        created = category_service.create_category(db, name=name, category_type=category_type)
    except DomainError as exc:
        return _render_categories_panel(request, db, flash_error=str(exc))
    return _render_categories_panel(request, db, flash_message=f"已新增分類「{created.name}」。")


@router.post("/categories/{category_id}/edit", response_class=HTMLResponse)
def edit_category_action(
    category_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    name: Annotated[str, Form()],
) -> HTMLResponse:
    """Handle HTMX Category rename."""
    try:
        updated = category_service.update_category(db, category_id, name=name)
    except DomainError as exc:
        return _render_categories_panel(request, db, flash_error=str(exc))
    return _render_categories_panel(request, db, flash_message=f"已重新命名為「{updated.name}」。")


@router.post("/categories/{category_id}/archive", response_class=HTMLResponse)
def archive_category_action(
    category_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Category archive."""
    try:
        updated = category_service.archive_category(db, category_id)
    except DomainError as exc:
        return _render_categories_panel(request, db, flash_error=str(exc))
    return _render_categories_panel(request, db, flash_message=f"已封存分類「{updated.name}」。")


@router.post("/categories/{category_id}/unarchive", response_class=HTMLResponse)
def unarchive_category_action(
    category_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Category unarchive."""
    try:
        updated = category_service.unarchive_category(db, category_id)
    except DomainError as exc:
        return _render_categories_panel(request, db, flash_error=str(exc))
    return _render_categories_panel(request, db, flash_message=f"已恢復分類「{updated.name}」。")


@router.post("/categories/{category_id}/delete", response_class=HTMLResponse)
def delete_category_action(
    category_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Category hard-delete with archive protection feedback."""
    try:
        category_service.delete_category(db, category_id)
    except DomainError as exc:
        return _render_categories_panel(request, db, flash_error=str(exc))
    return _render_categories_panel(request, db, flash_message="已刪除分類。")


@router.post("/settings/demo/reset", response_class=HTMLResponse)
def reset_demo_data_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    confirm_reset: Annotated[str | None, Form()] = None,
) -> HTMLResponse:
    """Handle HTMX Demo dataset reset behind explicit confirmation guard."""
    settings = _get_settings(request)
    confirmed = str(confirm_reset or "").lower() in ("true", "on", "1")
    if not confirmed:
        context: dict[str, object] = {
            **_accounts_context(db, settings),
            **_categories_context(db),
            "demo_flash_message": None,
            "demo_flash_error": "請先勾選確認框，再執行 Demo 假資料重置。",
        }
        return templates.TemplateResponse(
            request,
            "partials/accounts_page_content.html",
            context=context,
        )

    summary = demo_service.reset_and_load_demo_data(db, currency=settings.default_currency)
    context = {
        **_accounts_context(db, settings),
        **_categories_context(db),
        "demo_flash_message": (
            f"已成功載入香港繁中 Demo 假資料（{summary.accounts_created} 個帳戶、"
            f"{summary.transactions_created} 筆交易、{summary.groups_created} 個分帳群組）。"
        ),
        "demo_flash_error": None,
    }
    return templates.TemplateResponse(
        request,
        "partials/accounts_page_content.html",
        context=context,
    )
