"""Server-rendered HTMX PWA routes for Split Groups and Group Expenses."""

import re
from datetime import date
from decimal import Decimal
from pathlib import Path
from typing import Annotated, cast

from fastapi import APIRouter, Depends, Form, HTTPException, Request, status
from fastapi.responses import HTMLResponse
from fastapi.templating import Jinja2Templates
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.models import (
    ROUNDING_MODE_LABELS,
    SPLIT_MODE_LABELS,
    CategoryType,
    RoundingMode,
    SplitMode,
)
from pocketledger.db.session import get_db
from pocketledger.domain.errors import DomainError, NotFoundError
from pocketledger.domain.fx import SUPPORTED_CURRENCIES, normalize_currency, quantize_rate
from pocketledger.domain.money import format_money, quantize_money
from pocketledger.domain.splitting import SplitInput
from pocketledger.services import accounts as account_service
from pocketledger.services import categories as category_service
from pocketledger.services import fx as fx_service
from pocketledger.services import groups as group_service
from pocketledger.services import settlements as settlement_service

PACKAGE_DIR = Path(__file__).resolve().parent.parent
TEMPLATES_DIR = PACKAGE_DIR / "templates"

templates = Jinja2Templates(directory=str(TEMPLATES_DIR))
router = APIRouter(include_in_schema=False)


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


def _parse_member_names(raw: str) -> list[str]:
    if not raw.strip():
        return []
    return [part.strip() for part in re.split(r"[,，\n\r]+", raw) if part.strip()]


def _parse_optional_date(raw: str | None) -> date | None:
    if raw is None or not raw.strip():
        return None
    return date.fromisoformat(raw.strip())


def _parse_optional_int(raw: str | None) -> int | None:
    if raw is None or not raw.strip():
        return None
    return int(raw.strip())


def _parse_optional_money(raw: str | None) -> Decimal | None:
    if raw is None or not raw.strip():
        return None
    return quantize_money(raw.strip())


def _parse_optional_rate(raw: str | None) -> Decimal | None:
    if raw is None or not raw.strip():
        return None
    return quantize_rate(raw.strip())


def _build_group_fx_rates_map(
    db: Session,
    *,
    group_currency: str,
    base_currency: str,
) -> dict[str, str]:
    fx_service.seed_default_exchange_rates(db, base_currency=base_currency)
    rates: dict[str, str] = {}
    for code, _ in SUPPORTED_CURRENCIES:
        try:
            rate = fx_service.resolve_rate(
                db,
                from_currency=code,
                to_currency=group_currency,
            )
            rates[code] = str(rate)
        except DomainError:
            continue
    return rates


def _groups_list_context(
    db: Session,
    settings: Settings,
    *,
    flash_message: str | None = None,
    flash_error: str | None = None,
) -> dict[str, object]:
    groups = group_service.list_groups(db)
    return {
        "default_currency": settings.default_currency,
        "supported_currencies": SUPPORTED_CURRENCIES,
        "groups": groups,
        "format_money": format_money,
        "group_flash_message": flash_message,
        "group_flash_error": flash_error,
    }


def _group_detail_context(
    db: Session,
    group_id: int,
    settings: Settings,
    *,
    flash_message: str | None = None,
    flash_error: str | None = None,
    prefill_desc: str = "",
    prefill_amount: str = "",
    prefill_date: str | None = None,
    prefill_currency: str | None = None,
) -> dict[str, object]:
    detail = group_service.get_group(db, group_id)
    settlements = settlement_service.get_group_settlements(db, group_id)
    active_accounts = account_service.list_accounts(db, include_archived=False)
    expense_categories = category_service.list_categories(
        db, category_type=CategoryType.EXPENSE, include_archived=False
    )
    fx_rates_to_group = _build_group_fx_rates_map(
        db,
        group_currency=detail.currency,
        base_currency=settings.default_currency,
    )
    last_used_currency = detail.expenses[0].currency if detail.expenses else detail.currency
    if prefill_currency and prefill_currency.strip():
        try:
            last_used_currency = normalize_currency(prefill_currency)
        except DomainError:
            pass
    return {
        "default_currency": settings.default_currency,
        "supported_currencies": SUPPORTED_CURRENCIES,
        "fx_rates_to_group": fx_rates_to_group,
        "last_used_currency": last_used_currency,
        "group": detail,
        "settlements": settlements,
        "active_accounts": active_accounts,
        "expense_categories": expense_categories,
        "split_modes": list(SplitMode),
        "split_mode_labels": SPLIT_MODE_LABELS,
        "rounding_mode_labels": ROUNDING_MODE_LABELS,
        "format_money": format_money,
        "today_iso": date.today().isoformat(),
        "prefill_desc": prefill_desc,
        "prefill_amount": prefill_amount,
        "prefill_date": prefill_date or date.today().isoformat(),
        "detail_flash_message": flash_message,
        "detail_flash_error": flash_error,
    }


def _render_groups_list_panel(
    request: Request,
    db: Session,
    *,
    flash_message: str | None = None,
    flash_error: str | None = None,
) -> HTMLResponse:
    settings = _get_settings(request)
    return templates.TemplateResponse(
        request,
        "partials/groups_list_panel.html",
        context=_groups_list_context(
            db, settings, flash_message=flash_message, flash_error=flash_error
        ),
    )


def _render_group_detail_panel(
    request: Request,
    db: Session,
    group_id: int,
    *,
    flash_message: str | None = None,
    flash_error: str | None = None,
) -> HTMLResponse:
    settings = _get_settings(request)
    try:
        ctx = _group_detail_context(
            db, group_id, settings, flash_message=flash_message, flash_error=flash_error
        )
    except NotFoundError as exc:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from exc
    return templates.TemplateResponse(request, "partials/group_detail_panel.html", context=ctx)


@router.get("/groups", response_class=HTMLResponse)
def groups_page(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Render the Split Groups list PWA tab."""
    settings = _get_settings(request)
    return templates.TemplateResponse(
        request,
        "groups.html",
        context={
            "active_tab": "groups",
            "page_title": "分帳群組",
            **_groups_list_context(db, settings),
        },
    )


@router.post("/groups/create", response_class=HTMLResponse)
def create_group_action(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    name: Annotated[str, Form()],
    self_name: Annotated[str, Form()] = "我",
    member_names: Annotated[str, Form()] = "",
    currency: Annotated[str | None, Form()] = None,
) -> HTMLResponse:
    """Handle HTMX Split Group creation."""
    settings = _get_settings(request)
    try:
        target_currency = (
            normalize_currency(currency)
            if currency is not None and currency.strip()
            else settings.default_currency
        )
        created = group_service.create_group(
            db,
            name=name,
            member_names=_parse_member_names(member_names),
            self_name=self_name or "我",
            currency=target_currency,
        )
    except DomainError as exc:
        return _render_groups_list_panel(request, db, flash_error=str(exc))
    return _render_groups_list_panel(
        request, db, flash_message=f"已建立分帳群組「{created.name}」。"
    )


@router.post("/groups/{group_id}/delete", response_class=HTMLResponse)
def delete_group_action(
    group_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Split Group deletion."""
    try:
        group_service.delete_group(db, group_id)
    except DomainError as exc:
        return _render_groups_list_panel(request, db, flash_error=str(exc))
    return _render_groups_list_panel(request, db, flash_message="已刪除分帳群組。")


@router.get("/groups/{group_id}", response_class=HTMLResponse)
def group_detail_page(
    group_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    prefill_desc: str = "",
    prefill_amount: str = "",
    prefill_date: str | None = None,
    prefill_currency: str | None = None,
) -> HTMLResponse:
    """Render a Split Group detail view with members and Group Expenses."""
    settings = _get_settings(request)
    try:
        ctx = _group_detail_context(
            db,
            group_id,
            settings,
            prefill_desc=prefill_desc,
            prefill_amount=prefill_amount,
            prefill_date=prefill_date,
            prefill_currency=prefill_currency,
        )
    except NotFoundError as exc:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from exc
    return templates.TemplateResponse(
        request,
        "group_detail.html",
        context={
            "active_tab": "groups",
            "page_title": "分帳詳情",
            **ctx,
        },
    )


@router.post("/groups/{group_id}/rename", response_class=HTMLResponse)
def rename_group_action(
    group_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    name: Annotated[str, Form()],
) -> HTMLResponse:
    """Handle HTMX Split Group rename."""
    try:
        updated = group_service.rename_group(db, group_id, name=name)
    except DomainError as exc:
        return _render_group_detail_panel(request, db, group_id, flash_error=str(exc))
    return _render_group_detail_panel(
        request, db, group_id, flash_message=f"已重新命名為「{updated.name}」。"
    )


@router.post("/groups/{group_id}/members/add", response_class=HTMLResponse)
def add_member_action(
    group_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    name: Annotated[str, Form()],
) -> HTMLResponse:
    """Handle HTMX Group Member addition."""
    try:
        created = group_service.add_member(db, group_id, name=name)
    except DomainError as exc:
        return _render_group_detail_panel(request, db, group_id, flash_error=str(exc))
    return _render_group_detail_panel(
        request, db, group_id, flash_message=f"已加入成員「{created.name}」。"
    )


@router.post("/groups/{group_id}/members/{member_id}/rename", response_class=HTMLResponse)
def rename_member_action(
    group_id: int,
    member_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    name: Annotated[str, Form()],
) -> HTMLResponse:
    """Handle HTMX Group Member rename."""
    try:
        updated = group_service.rename_member(db, group_id, member_id, name=name)
    except DomainError as exc:
        return _render_group_detail_panel(request, db, group_id, flash_error=str(exc))
    return _render_group_detail_panel(
        request, db, group_id, flash_message=f"已更新成員名稱為「{updated.name}」。"
    )


@router.post("/groups/{group_id}/members/{member_id}/delete", response_class=HTMLResponse)
def delete_member_action(
    group_id: int,
    member_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Group Member deletion."""
    try:
        group_service.delete_member(db, group_id, member_id)
    except DomainError as exc:
        return _render_group_detail_panel(request, db, group_id, flash_error=str(exc))
    return _render_group_detail_panel(request, db, group_id, flash_message="已移除成員。")


def _parse_expense_form_inputs(
    form_data: dict[str, object],
    participant_ids: list[str],
    split_mode: SplitMode,
) -> list[SplitInput]:
    inputs: list[SplitInput] = []
    for raw_id in participant_ids:
        member_id = int(raw_id)
        exact_val: Decimal | None = None
        shares_val: Decimal | None = None
        if split_mode == SplitMode.EXACT:
            raw_exact = str(form_data.get(f"exact_{member_id}", "")).strip()
            exact_val = quantize_money(raw_exact) if raw_exact else None
        elif split_mode == SplitMode.SHARES:
            raw_shares = str(form_data.get(f"shares_{member_id}", "")).strip()
            shares_val = Decimal(raw_shares) if raw_shares else Decimal("1")
        inputs.append(SplitInput(member_id=member_id, exact_amount=exact_val, shares=shares_val))
    return inputs


@router.post("/groups/{group_id}/expenses/create", response_class=HTMLResponse)
async def create_group_expense_action(
    group_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Group Expense creation."""
    settings = _get_settings(request)
    form = await request.form()
    try:
        payer_id = int(str(form.get("payer_member_id", "")))
        description = str(form.get("description", ""))
        total_amount = quantize_money(str(form.get("total_amount", "")))
        raw_currency = str(form.get("currency", "")).strip() or None
        fx_rate = _parse_optional_rate(str(form.get("fx_rate", "")))
        group_amount = _parse_optional_money(str(form.get("group_amount", "")))
        split_mode = SplitMode(str(form.get("split_mode", SplitMode.EQUAL.value)))
        use_exact_cent = str(form.get("use_exact_cent", "")).lower() in ("true", "on", "1")
        rounding_mode = RoundingMode.EXACT_CENT if use_exact_cent else RoundingMode.INTEGER
        occurred_on = _parse_optional_date(str(form.get("occurred_on", "")))
        participant_ids = [str(val) for val in form.getlist("participant_ids")]
        splits = _parse_expense_form_inputs(dict(form), participant_ids, split_mode)
        sync_personal_share = str(form.get("sync_personal_share", "")).lower() in (
            "true",
            "on",
            "1",
        )
        personal_account_id = _parse_optional_int(str(form.get("personal_account_id", "")))
        personal_category_id = _parse_optional_int(str(form.get("personal_category_id", "")))

        created = group_service.create_group_expense(
            db,
            group_id,
            payer_member_id=payer_id,
            description=description,
            total_amount=total_amount,
            currency=raw_currency,
            fx_rate=fx_rate,
            group_amount=group_amount,
            split_mode=split_mode,
            rounding_mode=rounding_mode,
            splits=splits,
            occurred_on=occurred_on,
            sync_personal_share=sync_personal_share,
            personal_account_id=personal_account_id,
            personal_category_id=personal_category_id,
            base_currency=settings.default_currency,
        )
    except (DomainError, ValueError, TypeError) as exc:
        return _render_group_detail_panel(request, db, group_id, flash_error=str(exc))
    return _render_group_detail_panel(
        request, db, group_id, flash_message=f"已新增群組支出「{created.description}」。"
    )


@router.post("/groups/{group_id}/expenses/{expense_id}/edit", response_class=HTMLResponse)
async def edit_group_expense_action(
    group_id: int,
    expense_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Group Expense update."""
    settings = _get_settings(request)
    form = await request.form()
    try:
        payer_id = int(str(form.get("payer_member_id", "")))
        description = str(form.get("description", ""))
        total_amount = quantize_money(str(form.get("total_amount", "")))
        raw_currency = str(form.get("currency", "")).strip() or None
        fx_rate = _parse_optional_rate(str(form.get("fx_rate", "")))
        group_amount = _parse_optional_money(str(form.get("group_amount", "")))
        split_mode = SplitMode(str(form.get("split_mode", SplitMode.EQUAL.value)))
        use_exact_cent = str(form.get("use_exact_cent", "")).lower() in ("true", "on", "1")
        rounding_mode = RoundingMode.EXACT_CENT if use_exact_cent else RoundingMode.INTEGER
        occurred_on = _parse_optional_date(str(form.get("occurred_on", "")))
        participant_ids = [str(val) for val in form.getlist("participant_ids")]
        splits = _parse_expense_form_inputs(dict(form), participant_ids, split_mode)
        sync_personal_share = str(form.get("sync_personal_share", "")).lower() in (
            "true",
            "on",
            "1",
        )
        personal_account_id = _parse_optional_int(str(form.get("personal_account_id", "")))
        personal_category_id = _parse_optional_int(str(form.get("personal_category_id", "")))

        group_service.update_group_expense(
            db,
            group_id,
            expense_id,
            payer_member_id=payer_id,
            description=description,
            total_amount=total_amount,
            currency=raw_currency,
            fx_rate=fx_rate,
            group_amount=group_amount,
            split_mode=split_mode,
            rounding_mode=rounding_mode,
            splits=splits,
            occurred_on=occurred_on,
            sync_personal_share=sync_personal_share,
            personal_account_id=personal_account_id,
            personal_category_id=personal_category_id,
            base_currency=settings.default_currency,
        )
    except (DomainError, ValueError, TypeError) as exc:
        return _render_group_detail_panel(request, db, group_id, flash_error=str(exc))
    return _render_group_detail_panel(request, db, group_id, flash_message="已更新群組支出。")


@router.post("/groups/{group_id}/expenses/{expense_id}/delete", response_class=HTMLResponse)
def delete_group_expense_action(
    group_id: int,
    expense_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Group Expense deletion."""
    try:
        group_service.delete_group_expense(db, group_id, expense_id)
    except DomainError as exc:
        return _render_group_detail_panel(request, db, group_id, flash_error=str(exc))
    return _render_group_detail_panel(request, db, group_id, flash_message="已刪除群組支出。")


@router.post("/groups/{group_id}/settlements/create", response_class=HTMLResponse)
def create_settlement_action(
    group_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    from_member_id: Annotated[int, Form()],
    to_member_id: Annotated[int, Form()],
    amount: Annotated[str, Form()],
    settled_on: Annotated[str | None, Form()] = None,
    note: Annotated[str, Form()] = "",
) -> HTMLResponse:
    """Handle HTMX Settlement Record creation."""
    try:
        parsed_amount = quantize_money(amount)
        parsed_date = _parse_optional_date(settled_on)
        settlement_service.create_settlement_record(
            db,
            group_id,
            from_member_id=from_member_id,
            to_member_id=to_member_id,
            amount=parsed_amount,
            settled_on=parsed_date,
            note=note,
        )
    except (DomainError, ValueError, TypeError) as exc:
        return _render_group_detail_panel(request, db, group_id, flash_error=str(exc))
    return _render_group_detail_panel(request, db, group_id, flash_message="已記錄結算還款。")


@router.post("/groups/{group_id}/settlements/{settlement_id}/delete", response_class=HTMLResponse)
def delete_settlement_action(
    group_id: int,
    settlement_id: int,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> HTMLResponse:
    """Handle HTMX Settlement Record deletion."""
    try:
        settlement_service.delete_settlement_record(db, group_id, settlement_id)
    except DomainError as exc:
        return _render_group_detail_panel(request, db, group_id, flash_error=str(exc))
    return _render_group_detail_panel(request, db, group_id, flash_message="已撤銷結算紀錄。")
