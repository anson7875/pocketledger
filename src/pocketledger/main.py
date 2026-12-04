"""FastAPI application factory and ASGI entrypoint."""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles
from sqlalchemy import inspect
from starlette.responses import Response
from starlette.types import Scope

from pocketledger.api.v1 import api_v1_router
from pocketledger.config import Settings
from pocketledger.db.session import create_db_engine, create_session_factory
from pocketledger.services.categories import seed_default_categories
from pocketledger.services.fx import seed_default_exchange_rates
from pocketledger.services.receipt_rules import seed_default_merchant_rules
from pocketledger.services.recurring import process_due_recurring_rules
from pocketledger.web.routes import router as web_router

PACKAGE_DIR = Path(__file__).resolve().parent
STATIC_DIR = PACKAGE_DIR / "static"


class _RevalidatingStaticFiles(StaticFiles):
    """Serve local static assets with ETag revalidation to prevent stale CSS/JS."""

    async def get_response(self, path: str, scope: Scope) -> Response:
        response = await super().get_response(path, scope)
        response.headers.setdefault("Cache-Control", "no-cache")
        return response


def create_app(settings: Settings | None = None) -> FastAPI:
    """Create and configure the PocketLedger FastAPI application."""
    resolved_settings = settings or Settings()
    engine = create_db_engine(resolved_settings.database_url)
    session_factory = create_session_factory(engine)

    @asynccontextmanager
    async def lifespan(_app: FastAPI) -> AsyncIterator[None]:
        inspector = inspect(engine)
        if inspector.has_table("categories"):
            with session_factory() as db:
                seed_default_categories(db)
                if inspector.has_table("merchant_category_rules"):
                    seed_default_merchant_rules(db)
                if inspector.has_table("exchange_rates"):
                    seed_default_exchange_rates(
                        db, base_currency=resolved_settings.default_currency
                    )
                if inspector.has_table("recurring_rules"):
                    process_due_recurring_rules(db)
        try:
            yield
        finally:
            engine.dispose()

    app = FastAPI(
        title=resolved_settings.app_name,
        version=resolved_settings.app_version,
        docs_url="/docs",
        redoc_url="/redoc",
        openapi_url="/openapi.json",
        lifespan=lifespan,
    )
    app.state.settings = resolved_settings
    app.state.engine = engine
    app.state.session_factory = session_factory

    app.mount("/static", _RevalidatingStaticFiles(directory=str(STATIC_DIR)), name="static")
    app.include_router(api_v1_router)
    app.include_router(web_router)
    return app


app = create_app()
