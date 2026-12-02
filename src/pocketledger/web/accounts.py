"""Server-rendered HTMX PWA routes for Accounts and Categories management."""

import json
from datetime import date
from pathlib import Path
from typing import Annotated, cast

from fastapi import APIRouter, Depends, File, Form, Request, UploadFile
from fastapi.responses import HTMLResponse
from fastapi.templating import Jinja2Templates
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.models import (
    ACCOUNT_TYPE_LABELS,
    CATEGORY_TYPE_LABELS,
    RECURRING_FREQUENCY_LABELS,
    AccountType,
    CategoryType,
    RecurringFrequency,
    TransactionType,
)
from pocketledger.db.session import get_db
from pocketledger.domain.errors import DomainError
from pocketledger.domain.fx import SUPPORTED_CURRENCIES, quantize_rate
from pocketledger.domain.money import ZERO, format_money, quantize_money
from pocketledger.domain.recurring import NTH_LABELS, WEEKDAY_LABELS
from pocketledger.services import accounts as account_service
from pocketledger.services import backup as backup_service
from pocketledger.services import budget as budget_service
from pocketledger.services import categories as category_service
from pocketledger.services import demo as demo_service
from pocketledger.services import fx as fx_service
from pocketledger.services import receipt_rules as receipt_rule_service
from pocketledger.services import recurring as recurring_service
from pocketledger.services import transactions as tx_service
from pocketledger.web.icons import (
    category_icon_badge_classes,
    render_category_icon,
    render_icon,
)

_MAX_BACKUP_BYTES = 10 * 1024 * 1024

PACKAGE_DIR = Path(__file__).resolve().parent.parent
TEMPLATES_DIR = PACKAGE_DIR / "templates"

templates = Jinja2Templates(directory=str(TEMPLATES_DIR))
router = APIRouter(include_in_schema=False)


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


def _schedule_ui_context() -> dict[str, object]:
    return {
        "recurring_frequencies": list(RecurringFrequency),
        "recurring_frequency_labels": RECURRING_FREQUENCY_LABELS,
        "weekday_options": list(WEEKDAY_LABELS.items()),
        "nth_options": list(NTH_LABELS.items()),
        "today_iso": date.today().isoformat(),
    }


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
    account_base_balances = {
        item.id: account_service.convert_balance_to_base(
            db, item.balance, item.currency, settings.default_currency
        )
        for item in active_accounts
    }
    total_balance = quantize_money(sum(account_base_balances.values(), start=ZERO))
    expense_categories = category_service.list_categories(
        db, category_type=CategoryType.EXPENSE, include_archived=False
    )
    income_categories = category_service.list_categories(
        db, category_type=CategoryType.INCOME, include_archived=False
    )
    return {
        "active_accounts": active_accounts,
        "archived_accounts": archived_accounts,
        "account_base_balances": account_base_balances,
        "supported_currencies": SUPPORTED_CURRENCIES,
        "expense_categories": expense_categories,
        "income_categories": income_categories,
        "total_balance": total_balance,
        "total_balance_display": format_money(total_balance, settings.default_currency),
        "default_currency": settings.default_currency,
        "account_types": list(AccountType),
        "account_type_labels": ACCOUNT_TYPE_LABELS,
        "format_money": format_money,
        "render_icon": render_icon,
        "render_category_icon": render_category_icon,
        "category_icon_badge_classes": category_icon_badge_classes,
        "account_flash_message": flash_message,
        "account_flash_error": flash_error,
        **_schedule_ui_context(),
    }


def _recurring_context(
    db: Session,
    *,
    flash_message: str | None = None,
    flash_error: str | None = None,
) -> dict[str, object]:
    return {
        "recurring_rules": recurring_service.list_recurring_rules(db),
        "recurring_flash_message": flash_message,
        "recurring_flash_error": flash_error,
        **_schedule_ui_context(),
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
        "render_category_icon": render_category_icon,
        "category_icon_badge_classes": category_icon_badge_classes,
        "category_flash_message": flash_message,
        "category_flash_error": flash_error,
    }


@router.get("/accounts", response_class=HTMLResponse)
def accounts_page(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Render the clean Accounts and Recurring Rules management PWA tab."""
    settings = _get_settings(request)
    recurring_service.process_due_recurring_rules(db)
    context: dict[str, object] = {
        "active_tab": "accounts",
        "page_title": "帳戶",
        **_accounts_context(db, settings),
        **_recurring_context(db),
    }
    return templates.TemplateResponse(request, "accounts.html", context=context)


def _settings_context(
    db: Session,
    settings: Settings,
    *,
    budget_flash_message: str | None = None,
    budget_flash_error: str | None = None,
    category_flash_message: str | None = None,
    category_flash_error: str | None = None,
    merchant_rule_flash_message: str | None = None,
    merchant_rule_flash_error: str | None = None,
    fx_flash_message: str | None = None,
    fx_flash_error: str | None = None,
    demo_flash_message: str | None = None,
    demo_flash_error: str | None = None,
    backup_flash_message: str | None = None,
    backup_flash_error: str | None = None,
) -> dict[str, object]:
    return {
        "default_currency": settings.default_currency,
        "format_money": format_money,
        "monthly_budget": budget_service.get_monthly_budget(db),
        "budget_flash_message": budget_flash_message,
        "budget_flash_error": budget_flash_error,
        **_categories_context(
            db,
            flash_message=category_flash_message,
            flash_error=category_flash_error,
        ),
        "merchant_rules": receipt_rule_service.list_merchant_rules(db),
        "merchant_rule_flash_message": merchant_rule_flash_message,
        "merchant_rule_flash_error": merchant_rule_flash_error,
        "fx_rates": fx_service.list_latest_exchange_rates(
            db, to_currency=settings.default_currency
        ),
        "supported_currencies": [
            (code, label)
            for code, label in SUPPORTED_CURRENCIES
            if code != settings.default_currency
        ],
        "fx_flash_message": fx_flash_message,
        "fx_flash_error": fx_flash_error,
        "demo_flash_message": demo_flash_message,
        "demo_flash_error": demo_flash_error,
        "backup_flash_message": backup_flash_message,
        "backup_flash_error": backup_flash_error,
    }


@router.get("/settings", response_class=HTMLResponse)
def settings_page(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Render the dedicated Settings PWA page (budget, categories, backup, and demo reset)."""
    settings = _get_settings(request)
    context: dict[str, object] = {
        "active_tab": "settings",
        "page_title": "設定",
        **_settings_context(db, settings),
    }
    return templates.TemplateResponse(request, "settings.html", context=context)


def _render_settings_page_content(
    request: Request,
    db: Session,
    *,
    budget_flash_message: str | None = None,
    budget_flash_error: str | None = None,
    category_flash_message: str | None = None,
    category_flash_error: str | None = None,
    merchant_rule_flash_message: str | None = None,
    merchant_rule_flash_error: str | None = None,
    fx_flash_message: str | None = None,
    fx_flash_error: str | None = None,
    demo_flash_message: str | None = None,
    demo_flash_error: str | None = None,
    backup_flash_message: str | None = None,
    backup_flash_error: str | None = None,
) -> HTMLResponse:
    settings = _get_settings(request)
    return templates.TemplateResponse(
        request,
        "partials/settings_page_content.html",
        context=_settings_context(
            db,
            settings,
            budget_flash_message=budget_flash_message,
            budget_flash_error=budget_flash_error,
            category_flash_message=category_flash_message,
            category_flash_error=category_flash_error,
            merchant_rule_flash_message=merchant_rule_flash_message,
            merchant_rule_flash_error=merchant_rule_flash_error,
            fx_flash_message=fx_flash_message,
            fx_flash_error=fx_flash_error,
            demo_flash_message=demo_flash_message,
            demo_flash_error=demo_flash_error,
            backup_flash_message=backup_flash_message,
            backup_flash_error=backup_flash_error,
        ),
    )


def _render_accounts_page_content(
    request: Request,
    db: Session,
    *,
    account_flash_message: str | None = None,
    account_flash_error: str | None = None,
    recurring_flash_message: str | None = None,
    recurring_flash_error: str | None = None,
) -> HTMLResponse:
    settings = _get_settings(request)
    context: dict[str, object] = {
        **_accounts_context(
            db,
            settings,
            flash_message=account_flash_message,
            flash_error=account_flash_error,
        ),
        **_recurring_context(
            db,
            flash_message=recurring_flash_message,
            flash_error=recurring_flash_error,
        ),
    }
    return templates.TemplateResponse(
        request,
        "partials/accounts_page_content.html",
        context=context,
    )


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


def _parse_optional_int(raw: str | None) -> int | None:
    if raw is None or not raw.strip():
        return None
    return int(raw.strip())


def _parse_optional_date(raw: str | None) -> date | None:
    if raw is None or not raw.strip():
        return None
    return date.fromisoformat(raw.strip())


@router.post("/accounts/create", response_class=HTMLResponse)
def create_account_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    name: Annotated[str, Form()],
    account_type: Annotated[AccountType, Form()],
    initial_balance: Annotated[str, Form()] = "0",
    currency: Annotated[str, Form()] = "",
    is_default: Annotated[bool, Form()] = False,
    enable_recurring: Annotated[str | None, Form()] = None,
    recurring_transaction_type: Annotated[str | None, Form()] = None,
    recurring_name: Annotated[str | None, Form()] = None,
    recurring_amount: Annotated[str | None, Form()] = None,
    recurring_category_id: Annotated[str | None, Form()] = None,
    recurring_frequency: Annotated[str | None, Form()] = None,
    recurring_day_of_month: Annotated[str | None, Form()] = None,
    recurring_weekday: Annotated[str | None, Form()] = None,
    recurring_nth_weekday: Annotated[str | None, Form()] = None,
    recurring_start_on: Annotated[str | None, Form()] = None,
) -> HTMLResponse:
    """Handle HTMX Account creation with optional inline Recurring Rule setup."""
    settings = _get_settings(request)
    with_recurring = str(enable_recurring or "").lower() in ("true", "on", "1")
    created_account_id: int | None = None
    try:
        parsed_balance = quantize_money(initial_balance or "0")

        rr_type: TransactionType | None = None
        rr_amount = ZERO
        rr_cat_id: int | None = None
        rr_freq: RecurringFrequency | None = None
        rr_dom: int | None = None
        rr_wd: int | None = None
        rr_nth: int | None = None
        rr_start: date | None = None
        rr_name = ""

        if with_recurring:
            rr_name = (recurring_name or "").strip()
            if not rr_name:
                raise DomainError("請輸入定期收支項目名稱。")
            rr_type = TransactionType(
                (recurring_transaction_type or TransactionType.INCOME.value).strip()
            )
            rr_amount = quantize_money((recurring_amount or "").strip())
            rr_cat_id = _parse_optional_int(recurring_category_id)
            if rr_cat_id is None:
                raise DomainError("請選擇定期收支分類。")
            rr_freq = RecurringFrequency(
                (recurring_frequency or RecurringFrequency.MONTHLY_DAY.value).strip()
            )
            rr_dom = _parse_optional_int(recurring_day_of_month)
            rr_wd = _parse_optional_int(recurring_weekday)
            rr_nth = _parse_optional_int(recurring_nth_weekday)
            rr_start = _parse_optional_date(recurring_start_on)

        created = account_service.create_account(
            db,
            name=name,
            account_type=account_type,
            initial_balance=parsed_balance,
            currency=(currency.strip() or settings.default_currency),
            is_default=is_default,
        )
        created_account_id = created.id

        if with_recurring and rr_type and rr_cat_id is not None and rr_freq:
            recurring_service.create_recurring_rule(
                db,
                name=rr_name,
                transaction_type=rr_type,
                account_id=created.id,
                category_id=rr_cat_id,
                amount=rr_amount,
                frequency=rr_freq,
                day_of_month=rr_dom,
                weekday=rr_wd,
                nth_weekday=rr_nth,
                start_on=rr_start,
            )
    except (DomainError, ValueError, TypeError) as exc:
        if created_account_id is not None:
            account_service.delete_account(db, created_account_id)
        return _render_accounts_page_content(request, db, account_flash_error=str(exc))

    msg = (
        f"已新增帳戶「{created.name}」並建立定期規則。"
        if with_recurring
        else f"已新增帳戶「{created.name}」。"
    )
    return _render_accounts_page_content(request, db, account_flash_message=msg)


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


@router.post("/settings/budget/update", response_class=HTMLResponse)
def update_settings_budget_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    amount: Annotated[str, Form()],
) -> HTMLResponse:
    """Set Monthly Budget from the dedicated Settings page."""
    settings = _get_settings(request)
    try:
        parsed_amount = quantize_money(amount)
        saved = budget_service.set_monthly_budget(db, parsed_amount)
    except (DomainError, ValueError, TypeError) as exc:
        return _render_settings_page_content(request, db, budget_flash_error=str(exc))
    return _render_settings_page_content(
        request,
        db,
        budget_flash_message=f"已更新每月預算為 {format_money(saved, settings.default_currency)}。",
    )


@router.post("/settings/budget/clear", response_class=HTMLResponse)
def clear_settings_budget_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Clear Monthly Budget from the dedicated Settings page."""
    budget_service.clear_monthly_budget(db)
    return _render_settings_page_content(request, db, budget_flash_message="已清除每月預算。")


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
        return _render_settings_page_content(
            request,
            db,
            demo_flash_error="請先勾選確認框，再執行 Demo 假資料重置。",
        )

    summary = demo_service.reset_and_load_demo_data(db, currency=settings.default_currency)
    return _render_settings_page_content(
        request,
        db,
        demo_flash_message=(
            f"已成功載入香港繁中 Demo 假資料（{summary.accounts_created} 個帳戶、"
            f"{summary.transactions_created} 筆交易、{summary.groups_created} 個分帳群組）。"
        ),
    )


@router.post("/settings/demo/clear", response_class=HTMLResponse)
def clear_all_data_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    confirm_clear: Annotated[str | None, Form()] = None,
) -> HTMLResponse:
    """Erase all user ledger data and restore default Categories behind confirmation guard."""
    confirmed = str(confirm_clear or "").lower() in ("true", "on", "1")
    if not confirmed:
        return _render_settings_page_content(
            request,
            db,
            demo_flash_error="請先勾選確認框，再執行清空所有資料操作。",
        )

    summary = demo_service.clear_all_data_to_default(db)
    return _render_settings_page_content(
        request,
        db,
        demo_flash_message=(
            f"已清空所有帳本資料並恢復初始預設（保留 {summary.categories_seeded} 個預設分類）。"
        ),
    )


@router.post("/settings/backup/restore", response_class=HTMLResponse)
async def restore_backup_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    backup_file: Annotated[UploadFile | None, File()] = None,
    confirm_restore: Annotated[str | None, Form()] = None,
) -> HTMLResponse:
    """Parse an uploaded JSON backup in memory and atomically restore local data."""
    confirmed = str(confirm_restore or "").lower() in ("true", "on", "1")
    if not confirmed:
        return _render_settings_page_content(
            request,
            db,
            backup_flash_error="請先勾選確認框，再執行備份還原。",
        )
    if backup_file is None or not backup_file.filename:
        return _render_settings_page_content(
            request,
            db,
            backup_flash_error="請先選擇有效的 JSON 備份檔案。",
        )

    raw_bytes = await backup_file.read(_MAX_BACKUP_BYTES + 1)
    if len(raw_bytes) > _MAX_BACKUP_BYTES:
        return _render_settings_page_content(
            request,
            db,
            backup_flash_error="備份檔案過大（上限 10 MB）。",
        )
    if not raw_bytes:
        return _render_settings_page_content(
            request,
            db,
            backup_flash_error="備份檔案內容為空。",
        )

    try:
        payload = json.loads(raw_bytes.decode("utf-8"))
        summary = backup_service.restore_backup_payload(db, payload)
    except (UnicodeDecodeError, json.JSONDecodeError):
        return _render_settings_page_content(
            request,
            db,
            backup_flash_error="備份檔案不是有效的 UTF-8 JSON 格式，未更動任何本地資料。",
        )
    except DomainError as exc:
        return _render_settings_page_content(
            request,
            db,
            backup_flash_error=f"還原失敗（未更動本地資料）：{exc}",
        )

    return _render_settings_page_content(
        request,
        db,
        backup_flash_message=(
            f"已成功從備份檔還原（{summary.accounts_restored} 個帳戶、"
            f"{summary.transactions_restored} 筆交易、{summary.groups_restored} 個分帳群組）。"
        ),
    )


@router.post("/recurring/create", response_class=HTMLResponse)
def create_recurring_rule_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    account_id: Annotated[int, Form()],
    transaction_type: Annotated[TransactionType, Form()],
    name: Annotated[str, Form()],
    amount: Annotated[str, Form()],
    category_id: Annotated[int, Form()],
    frequency: Annotated[RecurringFrequency, Form()],
    day_of_month: Annotated[str | None, Form()] = None,
    weekday: Annotated[str | None, Form()] = None,
    nth_weekday: Annotated[str | None, Form()] = None,
    start_on: Annotated[str | None, Form()] = None,
) -> HTMLResponse:
    """Handle HTMX Recurring Rule creation."""
    try:
        created = recurring_service.create_recurring_rule(
            db,
            name=name,
            transaction_type=transaction_type,
            account_id=account_id,
            category_id=category_id,
            amount=quantize_money(amount),
            frequency=frequency,
            day_of_month=_parse_optional_int(day_of_month),
            weekday=_parse_optional_int(weekday),
            nth_weekday=_parse_optional_int(nth_weekday),
            start_on=_parse_optional_date(start_on),
        )
    except (DomainError, ValueError, TypeError) as exc:
        return _render_accounts_page_content(request, db, recurring_flash_error=str(exc))
    return _render_accounts_page_content(
        request,
        db,
        recurring_flash_message=f"已新增定期規則「{created.name}」（{created.schedule_label}）。",
    )


@router.post("/recurring/{rule_id}/toggle", response_class=HTMLResponse)
def toggle_recurring_rule_action(
    rule_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    is_active: Annotated[str, Form()],
) -> HTMLResponse:
    """Handle HTMX Recurring Rule pause/resume toggle."""
    target_active = is_active.strip().lower() in ("true", "on", "1")
    try:
        updated = recurring_service.toggle_recurring_rule(db, rule_id, is_active=target_active)
    except DomainError as exc:
        return _render_accounts_page_content(request, db, recurring_flash_error=str(exc))
    status_label = "已恢復" if updated.is_active else "已暫停"
    return _render_accounts_page_content(
        request,
        db,
        recurring_flash_message=f"{status_label}定期規則「{updated.name}」。",
    )


@router.post("/recurring/{rule_id}/delete", response_class=HTMLResponse)
def delete_recurring_rule_action(
    rule_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Recurring Rule deletion."""
    try:
        recurring_service.delete_recurring_rule(db, rule_id)
    except DomainError as exc:
        return _render_accounts_page_content(request, db, recurring_flash_error=str(exc))
    return _render_accounts_page_content(request, db, recurring_flash_message="已刪除定期規則。")


@router.post("/recurring/run-due", response_class=HTMLResponse)
def run_due_recurring_rules_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Manually trigger due recurring transaction generation from PWA settings."""
    count = recurring_service.process_due_recurring_rules(db)
    msg = f"已自動補入 {count} 筆到期定期交易。" if count > 0 else "目前沒有已到期的定期收支項目。"
    return _render_accounts_page_content(request, db, recurring_flash_message=msg)


@router.post("/settings/merchant-rules/create", response_class=HTMLResponse)
def create_merchant_rule_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    keyword: Annotated[str, Form()] = "",
    category_id: Annotated[int | None, Form()] = None,
) -> HTMLResponse:
    """Handle HTMX Merchant Category Rule creation on the Settings page."""
    if category_id is None:
        return _render_settings_page_content(
            request, db, merchant_rule_flash_error="請選擇支出分類。"
        )
    try:
        rule = receipt_rule_service.create_merchant_rule(
            db,
            keyword=keyword,
            category_id=category_id,
        )
    except DomainError as exc:
        return _render_settings_page_content(request, db, merchant_rule_flash_error=str(exc))
    return _render_settings_page_content(
        request,
        db,
        merchant_rule_flash_message=f"已新增商戶規則「{rule.keyword}」→ {rule.category_name}。",
    )


@router.post("/settings/merchant-rules/{rule_id}/delete", response_class=HTMLResponse)
def delete_merchant_rule_action(
    rule_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Merchant Category Rule deletion on the Settings page."""
    try:
        receipt_rule_service.delete_merchant_rule(db, rule_id)
    except DomainError as exc:
        return _render_settings_page_content(request, db, merchant_rule_flash_error=str(exc))
    return _render_settings_page_content(
        request,
        db,
        merchant_rule_flash_message="已刪除商戶分類規則。",
    )


@router.post("/settings/fx-rates/save", response_class=HTMLResponse)
def save_fx_rate_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    from_currency: Annotated[str, Form()],
    rate: Annotated[str, Form()],
) -> HTMLResponse:
    """Create or update a manual FX rate snapshot targeting Base Currency."""
    settings = _get_settings(request)
    try:
        parsed_rate = quantize_rate(rate)
        saved = fx_service.upsert_exchange_rate(
            db,
            from_currency=from_currency,
            to_currency=settings.default_currency,
            rate=parsed_rate,
            source="manual",
        )
    except (DomainError, ValueError, TypeError) as exc:
        return _render_settings_page_content(request, db, fx_flash_error=str(exc))

    return _render_settings_page_content(
        request,
        db,
        fx_flash_message=(
            f"已更新匯率：1 {saved.from_currency} = {saved.rate} {saved.to_currency}。"
        ),
    )


@router.post("/settings/fx-rates/refresh", response_class=HTMLResponse)
def refresh_fx_rates_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Refresh FX rates from the dual-source public fetcher into local cache."""
    settings = _get_settings(request)
    custom_fetcher = cast(
        fx_service.FxRateFetcher | None,
        getattr(request.app.state, "fx_fetcher", None),
    )
    try:
        refreshed = fx_service.refresh_exchange_rates(
            db,
            base_currency=settings.default_currency,
            fetcher=custom_fetcher,
        )
    except DomainError as exc:
        return _render_settings_page_content(request, db, fx_flash_error=str(exc))

    return _render_settings_page_content(
        request,
        db,
        fx_flash_message=f"已更新 {len(refreshed)} 組即時市場匯率快取。",
    )


@router.post("/accounts/transfer", response_class=HTMLResponse)
def create_account_transfer_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    account_id: Annotated[int, Form()],
    to_account_id: Annotated[int, Form()],
    amount: Annotated[str, Form()],
    to_amount: Annotated[str | None, Form()] = None,
    occurred_on: Annotated[str | None, Form()] = None,
    note: Annotated[str, Form()] = "",
) -> HTMLResponse:
    """Execute a same-currency or cross-currency Account-to-Account Transfer from /accounts."""
    settings = _get_settings(request)
    try:
        parsed_amount = quantize_money(amount)
        parsed_to_amount = (
            quantize_money(to_amount) if to_amount is not None and to_amount.strip() else None
        )
        parsed_date = _parse_optional_date(occurred_on)
        created = tx_service.create_transaction(
            db,
            transaction_type=TransactionType.TRANSFER,
            account_id=account_id,
            to_account_id=to_account_id,
            to_amount=parsed_to_amount,
            amount=parsed_amount,
            occurred_on=parsed_date,
            note=note,
            base_currency=settings.default_currency,
        )
    except (DomainError, ValueError, TypeError) as exc:
        return _render_accounts_page_content(request, db, account_flash_error=str(exc))

    if created.to_amount is not None and created.to_currency:
        msg = (
            f"已完成跨幣別轉帳：{created.account_name} "
            f"({format_money(created.amount, created.currency)}) → "
            f"{created.to_account_name} ({format_money(created.to_amount, created.to_currency)})。"
        )
    else:
        msg = (
            f"已完成帳戶轉帳：{created.account_name} → {created.to_account_name} "
            f"({format_money(created.amount, created.currency)})。"
        )
    return _render_accounts_page_content(request, db, account_flash_message=msg)
