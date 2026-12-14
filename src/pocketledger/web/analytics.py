"""Server-rendered HTMX PWA routes for Net Worth history and Annual Summary."""

from pathlib import Path
from typing import Annotated, cast

from fastapi import APIRouter, Depends, Query, Request
from fastapi.responses import HTMLResponse
from fastapi.templating import Jinja2Templates
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.session import get_db
from pocketledger.domain.analytics import parse_months_range, parse_year_param
from pocketledger.domain.errors import DomainError
from pocketledger.domain.money import format_money
from pocketledger.services.analytics import get_analytics_overview, get_annual_summary
from pocketledger.services.recurring import process_due_recurring_rules
from pocketledger.web.formatting import format_money_html
from pocketledger.web.icons import category_icon_badge_classes, render_category_icon

PACKAGE_DIR = Path(__file__).resolve().parent.parent
TEMPLATES_DIR = PACKAGE_DIR / "templates"

templates = Jinja2Templates(directory=str(TEMPLATES_DIR))
router = APIRouter(include_in_schema=False)


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


def _analytics_context(
    db: Session,
    settings: Settings,
    *,
    months: int,
    year: int | None,
) -> dict[str, object]:
    try:
        safe_months = parse_months_range(months)
    except DomainError:
        safe_months = 6

    try:
        safe_year: int | None = parse_year_param(year)
    except DomainError:
        safe_year = None

    overview = get_analytics_overview(
        db,
        months=safe_months,
        base_currency=settings.default_currency,
    )
    annual = get_annual_summary(
        db,
        year=safe_year,
        base_currency=settings.default_currency,
    )
    return {
        "default_currency": settings.default_currency,
        "overview": overview,
        "annual": annual,
        "months": safe_months,
        "year": annual.year,
        "prev_year": annual.year - 1,
        "next_year": annual.year + 1,
        "format_money": format_money,
        "format_masked_money": format_money_html,
        "render_category_icon": render_category_icon,
        "category_icon_badge_classes": category_icon_badge_classes,
    }


@router.get("/analytics", response_class=HTMLResponse)
def analytics_page(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    settings: Annotated[Settings, Depends(_get_settings)],
    months: Annotated[int, Query()] = 6,
    year: Annotated[int | None, Query()] = None,
) -> HTMLResponse:
    """Render the Mobile-first PWA Net Worth & Annual Analytics page."""
    process_due_recurring_rules(db)
    ctx = _analytics_context(db, settings, months=months, year=year)
    return templates.TemplateResponse(
        request,
        "analytics.html",
        {
            "page_title": "淨資產與分析",
            "active_tab": "overview",
            **ctx,
        },
    )


@router.get("/analytics/panel", response_class=HTMLResponse)
def analytics_panel_partial(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    settings: Annotated[Settings, Depends(_get_settings)],
    months: Annotated[int, Query()] = 6,
    year: Annotated[int | None, Query()] = None,
) -> HTMLResponse:
    """Render the HTMX swap panel for range/year toggles on /analytics."""
    process_due_recurring_rules(db)
    ctx = _analytics_context(db, settings, months=months, year=year)
    return templates.TemplateResponse(
        request,
        "partials/analytics_panel.html",
        ctx,
    )
