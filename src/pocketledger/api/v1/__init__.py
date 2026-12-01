"""Version 1 JSON REST API router."""

from fastapi import APIRouter

from pocketledger.api.v1.accounts import router as accounts_router
from pocketledger.api.v1.categories import router as categories_router
from pocketledger.api.v1.health import router as health_router

api_v1_router = APIRouter(prefix="/api/v1")
api_v1_router.include_router(health_router)
api_v1_router.include_router(accounts_router)
api_v1_router.include_router(categories_router)
