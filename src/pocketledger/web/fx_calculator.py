"""Server-rendered HTMX PWA routes for the multi-currency FX Calculator."""

from decimal import Decimal
from pathlib import Path
from typing import Annotated, cast

from fastapi import APIRouter, Depends, Form, Query, Request
from fastapi.responses import HTMLResponse
from fastapi.templating import Jinja2Templates
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.session import get_db
from pocketledger.domain.errors import DomainError
from pocketledger.domain.fx import (
    SUPPORTED_CURRENCIES,
    SUPPORTED_CURRENCY_CODES,
    normalize_currency,
)
from pocketledger.domain.money import ZERO, quantize_money
from pocketledger.services import fx as fx_service
from pocketledger.web.formatting import format_money_html

PACKAGE_DIR = Path(__file__).resolve().parent.parent
TEMPLATES_DIR = PACKAGE_DIR / "templates"

templates = Jinja2Templates(directory=str(TEMPLATES_DIR))
router = APIRouter(include_in_schema=False)


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


def _parse_calc_amount(raw: str | None) -> tuple[Decimal, str | None]:
    cleaned = (raw or "").strip().replace(",", "")
    if not cleaned or cleaned == ".":
        return ZERO, None
    try:
        parsed = quantize_money(cleaned)
    except (ValueError, TypeError):
        return ZERO, "請輸入有效數字（例如 100 或 250.50）。"
    if parsed < ZERO:
        return ZERO, "金額不可為負數。"
    return parsed, None


def _resolve_source_currency(raw: str | None, *, default_currency: str) -> str:
    if not raw or not raw.strip():
        return default_currency
    try:
        norm = normalize_currency(raw)
    except DomainError:
        return default_currency
    return norm if norm in SUPPORTED_CURRENCY_CODES else default_currency


def _calculator_context(
    db: Session,
    settings: Settings,
    *,
    amount_raw: str | None,
    from_currency: str | None,
    refresh_status_text: str | None = None,
    refresh_status_kind: str | None = None,
) -> dict[str, object]:
    active_from = _resolve_source_currency(
        from_currency, default_currency=settings.default_currency
    )
    parsed_amount, calc_error = _parse_calc_amount(amount_raw)
    conversions = (
        []
        if calc_error is not None
        else fx_service.convert_to_all_currencies(
            db,
            amount=parsed_amount,
            from_currency=active_from,
            base_currency=settings.default_currency,
        )
    )
    fx_meta = fx_service.get_latest_fx_meta(db, to_currency=settings.default_currency)
    if refresh_status_text is None:
        date_suffix = f" · {fx_meta.latest_as_of_date}" if fx_meta.latest_as_of_date else ""
        if fx_meta.latest_source == "api":
            refresh_status_text = f"即時匯率{date_suffix}"
            refresh_status_kind = "live"
        else:
            refresh_status_text = f"本機快取匯率{date_suffix}"
            refresh_status_kind = "cache"

    return {
        "default_currency": settings.default_currency,
        "supported_currencies": SUPPORTED_CURRENCIES,
        "from_currency": active_from,
        "amount_input": (amount_raw if amount_raw is not None else "100"),
        "parsed_amount": parsed_amount,
        "conversions": conversions,
        "calc_error": calc_error,
        "fx_meta": fx_meta,
        "refresh_status_text": refresh_status_text,
        "refresh_status_kind": refresh_status_kind or "cache",
        "format_money": format_money_html,
    }


@router.get("/fx-calculator", response_class=HTMLResponse)
def fx_calculator_page(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    amount: Annotated[str | None, Query()] = None,
    from_currency: Annotated[str | None, Query()] = None,
) -> HTMLResponse:
    """Render the Mobile-first Dual-Theme Bento FX Calculator page."""
    settings = _get_settings(request)
    fx_service.seed_default_exchange_rates(db, base_currency=settings.default_currency)
    ctx = _calculator_context(
        db,
        settings,
        amount_raw=(amount if amount is not None else "100"),
        from_currency=from_currency,
    )
    return templates.TemplateResponse(
        request,
        "fx_calculator.html",
        context={
            "active_tab": "fx_calculator",
            "page_title": "匯率計算機",
            **ctx,
        },
    )


@router.get("/fx-calculator/convert", response_class=HTMLResponse)
def fx_calculator_convert_partial(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    amount: Annotated[str | None, Query()] = "",
    from_currency: Annotated[str | None, Query()] = None,
) -> HTMLResponse:
    """Return HTMX partial converting the typed amount into all other currencies."""
    settings = _get_settings(request)
    ctx = _calculator_context(
        db,
        settings,
        amount_raw=amount,
        from_currency=from_currency,
    )
    return templates.TemplateResponse(
        request,
        "partials/fx_calculator_results.html",
        context=ctx,
    )


@router.post("/fx-calculator/auto-refresh", response_class=HTMLResponse)
def fx_calculator_auto_refresh(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    amount: Annotated[str | None, Form()] = "100",
    from_currency: Annotated[str | None, Form()] = None,
    force: Annotated[bool, Query()] = True,
) -> HTMLResponse:
    """Auto-refresh FX rates on page load/refresh and return OOB status + results."""
    settings = _get_settings(request)
    custom_fetcher = cast(
        fx_service.FxRateFetcher | None,
        getattr(request.app.state, "fx_fetcher", None),
    )
    result = fx_service.auto_refresh_exchange_rates_if_stale(
        db,
        base_currency=settings.default_currency,
        fetcher=custom_fetcher,
        force=force,
    )
    date_suffix = f" · {result.latest_as_of_date}" if result.latest_as_of_date else ""
    if result.status == "offline_fallback":
        status_text = f"離線快取匯率{date_suffix}"
        status_kind = "offline"
    elif result.latest_source == "api" or result.refreshed:
        status_text = f"{result.message}{date_suffix}"
        status_kind = "live"
    else:
        status_text = f"{result.message}{date_suffix}"
        status_kind = "cache"

    ctx = _calculator_context(
        db,
        settings,
        amount_raw=amount,
        from_currency=from_currency,
        refresh_status_text=status_text,
        refresh_status_kind=status_kind,
    )
    return templates.TemplateResponse(
        request,
        "partials/fx_calculator_refresh_oob.html",
        context=ctx,
    )
