"""Version 1 JSON REST API router."""

from fastapi import APIRouter

from pocketledger.api.v1.accounts import router as accounts_router
from pocketledger.api.v1.analytics import router as analytics_router
from pocketledger.api.v1.backup import router as backup_router
from pocketledger.api.v1.budget import router as budget_router
from pocketledger.api.v1.categories import router as categories_router
from pocketledger.api.v1.demo import router as demo_router
from pocketledger.api.v1.fx import router as fx_router
from pocketledger.api.v1.groups import router as groups_router
from pocketledger.api.v1.health import router as health_router
from pocketledger.api.v1.overview import router as overview_router
from pocketledger.api.v1.receipts import router as receipts_router
from pocketledger.api.v1.recurring import router as recurring_router
from pocketledger.api.v1.transactions import router as transactions_router

api_v1_router = APIRouter(prefix="/api/v1")
api_v1_router.include_router(health_router)
api_v1_router.include_router(accounts_router)
api_v1_router.include_router(budget_router)
api_v1_router.include_router(categories_router)
api_v1_router.include_router(transactions_router)
api_v1_router.include_router(overview_router)
api_v1_router.include_router(groups_router)
api_v1_router.include_router(demo_router)
api_v1_router.include_router(backup_router)
api_v1_router.include_router(recurring_router)
api_v1_router.include_router(receipts_router)
api_v1_router.include_router(fx_router)
api_v1_router.include_router(analytics_router)
