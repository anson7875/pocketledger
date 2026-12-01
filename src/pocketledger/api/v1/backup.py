"""JSON API endpoints for local ledger backup export and restore."""

from datetime import UTC, datetime
from typing import Annotated, cast

from fastapi import APIRouter, Depends, HTTPException, Request, status
from fastapi.responses import JSONResponse
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.session import get_db
from pocketledger.domain.errors import DomainError
from pocketledger.schemas.backup import BackupRestoreRequest, BackupRestoreResponse
from pocketledger.services.backup import export_backup_payload, restore_backup_payload

router = APIRouter(prefix="/backup", tags=["backup"])


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


@router.get(
    "/export",
    summary="Download full local ledger backup as JSON",
)
def export_backup_endpoint(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> JSONResponse:
    """Export all categories, accounts, transactions, groups, splits, and settlements."""
    settings = _get_settings(request)
    payload = export_backup_payload(db, currency=settings.default_currency)
    stamp = datetime.now(UTC).strftime("%Y%m%d")
    return JSONResponse(
        content=payload,
        headers={"Content-Disposition": f'attachment; filename="pocketledger-backup-{stamp}.json"'},
    )


@router.post(
    "/restore",
    response_model=BackupRestoreResponse,
    summary="Atomically restore local ledger data from a JSON backup",
)
def restore_backup_endpoint(
    payload: BackupRestoreRequest,
    db: Annotated[Session, Depends(get_db)],
) -> BackupRestoreResponse:
    """Validate and atomically replace local ledger data from a JSON backup object."""
    if not payload.confirm:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="必須明確確認（confirm=true）才會覆蓋現有本地資料並還原備份。",
        )
    try:
        summary = restore_backup_payload(db, payload.backup)
    except DomainError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc
    return BackupRestoreResponse.model_validate(summary)
