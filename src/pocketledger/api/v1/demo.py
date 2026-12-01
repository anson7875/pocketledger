"""JSON API endpoint for loading and resetting synthetic Demo data."""

from typing import Annotated, cast

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.session import get_db
from pocketledger.schemas.demo import ClearResetResponse, DemoResetRequest, DemoResetResponse
from pocketledger.services.demo import clear_all_data_to_default, reset_and_load_demo_data

router = APIRouter(prefix="/demo", tags=["demo"])


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


@router.post(
    "/reset",
    response_model=DemoResetResponse,
    summary="Clear local data and load synthetic Hong Kong Demo dataset",
)
def reset_demo_endpoint(
    payload: DemoResetRequest,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> DemoResetResponse:
    """Reset local SQLite data and populate synthetic Demo records after explicit confirmation."""
    if not payload.confirm:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="必須明確確認（confirm=true）才會清除現有資料並載入 Demo 假資料。",
        )
    settings = _get_settings(request)
    summary = reset_and_load_demo_data(db, currency=settings.default_currency)
    return DemoResetResponse.model_validate(summary)


@router.post(
    "/clear",
    response_model=ClearResetResponse,
    summary="Clear all local data and restore empty factory defaults",
)
def clear_all_data_endpoint(
    payload: DemoResetRequest,
    db: Annotated[Session, Depends(get_db)],
) -> ClearResetResponse:
    """Erase all accounts, transactions, and groups, leaving fresh default categories."""
    if not payload.confirm:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="必須明確確認（confirm=true）才會清空現有資料並恢復預設。",
        )
    summary = clear_all_data_to_default(db)
    return ClearResetResponse.model_validate(summary)
