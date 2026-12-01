"""Server-rendered Mobile-first PWA routes."""

from pathlib import Path
from typing import cast

from fastapi import APIRouter, Request
from fastapi.responses import FileResponse, HTMLResponse
from fastapi.templating import Jinja2Templates

from pocketledger.config import Settings

PACKAGE_DIR = Path(__file__).resolve().parent.parent
TEMPLATES_DIR = PACKAGE_DIR / "templates"
STATIC_DIR = PACKAGE_DIR / "static"

templates = Jinja2Templates(directory=str(TEMPLATES_DIR))
router = APIRouter(include_in_schema=False)


def _base_context(request: Request, active_tab: str, page_title: str) -> dict[str, object]:
    settings = cast(Settings, request.app.state.settings)
    return {
        "active_tab": active_tab,
        "page_title": page_title,
        "default_currency": settings.default_currency,
    }


@router.get("/", response_class=HTMLResponse)
def overview_page(request: Request) -> HTMLResponse:
    """Render the Monthly Overview PWA tab."""
    return templates.TemplateResponse(
        request,
        "overview.html",
        context=_base_context(request, active_tab="overview", page_title="本月總覽"),
    )


@router.get("/transactions", response_class=HTMLResponse)
def transactions_page(request: Request) -> HTMLResponse:
    """Render the Transactions browser PWA tab."""
    return templates.TemplateResponse(
        request,
        "transactions.html",
        context=_base_context(request, active_tab="transactions", page_title="交易紀錄"),
    )


@router.get("/groups", response_class=HTMLResponse)
def groups_page(request: Request) -> HTMLResponse:
    """Render the Split Groups PWA tab."""
    return templates.TemplateResponse(
        request,
        "groups.html",
        context=_base_context(request, active_tab="groups", page_title="分帳群組"),
    )


@router.get("/accounts", response_class=HTMLResponse)
def accounts_page(request: Request) -> HTMLResponse:
    """Render the Accounts and Settings PWA tab."""
    return templates.TemplateResponse(
        request,
        "accounts.html",
        context=_base_context(request, active_tab="accounts", page_title="帳戶與設定"),
    )


@router.get("/partials/quick-entry-modal", response_class=HTMLResponse)
def quick_entry_modal(request: Request) -> HTMLResponse:
    """Render the Quick Entry bottom-sheet modal fragment."""
    return templates.TemplateResponse(
        request,
        "partials/quick_entry_modal.html",
        context=_base_context(request, active_tab="", page_title="快速記帳"),
    )


@router.get("/manifest.json")
def pwa_manifest() -> FileResponse:
    """Serve the local PWA web app manifest."""
    return FileResponse(
        path=STATIC_DIR / "manifest.json",
        media_type="application/manifest+json",
    )
