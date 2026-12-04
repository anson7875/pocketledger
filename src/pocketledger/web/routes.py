"""Server-rendered Mobile-first PWA routes."""

from pathlib import Path

from fastapi import APIRouter
from fastapi.responses import FileResponse

from pocketledger.web.accounts import router as accounts_router
from pocketledger.web.analytics import router as analytics_router
from pocketledger.web.fx_calculator import router as fx_calculator_router
from pocketledger.web.groups import router as groups_router
from pocketledger.web.quick_entry import router as quick_entry_router
from pocketledger.web.receipts import router as receipts_router
from pocketledger.web.transactions import router as transactions_router

PACKAGE_DIR = Path(__file__).resolve().parent.parent
STATIC_DIR = PACKAGE_DIR / "static"

router = APIRouter(include_in_schema=False)
router.include_router(transactions_router)
router.include_router(accounts_router)
router.include_router(quick_entry_router)
router.include_router(groups_router)
router.include_router(receipts_router)
router.include_router(analytics_router)
router.include_router(fx_calculator_router)


@router.get("/manifest.json")
def pwa_manifest() -> FileResponse:
    """Serve the local PWA web app manifest."""
    return FileResponse(
        path=STATIC_DIR / "manifest.json",
        media_type="application/manifest+json",
    )
