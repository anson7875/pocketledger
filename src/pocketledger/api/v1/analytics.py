"""Analytics, Net Worth history, and Annual Summary export REST API endpoints."""

from typing import Annotated, cast

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, status
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.session import get_db
from pocketledger.domain.analytics import render_annual_summary_csv
from pocketledger.domain.errors import DomainError
from pocketledger.schemas.analytics import AnalyticsOverviewResponse, AnnualSummaryResponse
from pocketledger.services.analytics import get_analytics_overview, get_annual_summary
from pocketledger.services.recurring import process_due_recurring_rules

router = APIRouter(prefix="/analytics", tags=["analytics"])


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


@router.get(
    "/overview",
    response_model=AnalyticsOverviewResponse,
    summary="Get Net Worth history and multi-month comparison",
)
def analytics_overview_endpoint(
    db: Annotated[Session, Depends(get_db)],
    settings: Annotated[Settings, Depends(_get_settings)],
    months: Annotated[int, Query()] = 6,
) -> AnalyticsOverviewResponse:
    """Return Net Worth history and Income vs Expense comparison for 6 or 12 months."""
    process_due_recurring_rules(db)
    try:
        overview = get_analytics_overview(
            db,
            months=months,
            base_currency=settings.default_currency,
        )
    except DomainError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc
    return AnalyticsOverviewResponse.model_validate(overview)


@router.get(
    "/annual",
    response_model=AnnualSummaryResponse,
    summary="Get Annual Summary",
)
def analytics_annual_endpoint(
    db: Annotated[Session, Depends(get_db)],
    settings: Annotated[Settings, Depends(_get_settings)],
    year: Annotated[int | None, Query()] = None,
) -> AnnualSummaryResponse:
    """Return full calendar-year cash-flow and Category summary in Base Currency."""
    process_due_recurring_rules(db)
    try:
        summary = get_annual_summary(
            db,
            year=year,
            base_currency=settings.default_currency,
        )
    except DomainError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc
    return AnnualSummaryResponse.model_validate(summary)


@router.get(
    "/export",
    summary="Export Annual Summary as CSV or JSON",
)
def analytics_export_endpoint(
    db: Annotated[Session, Depends(get_db)],
    settings: Annotated[Settings, Depends(_get_settings)],
    year: Annotated[int | None, Query()] = None,
    format: Annotated[str, Query()] = "csv",
) -> Response:
    """Download the Annual Summary report as a UTF-8 BOM CSV or JSON file."""
    fmt = format.strip().lower()
    if fmt not in {"csv", "json"}:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="匯出格式僅支援 csv 或 json。",
        )

    process_due_recurring_rules(db)
    try:
        summary = get_annual_summary(
            db,
            year=year,
            base_currency=settings.default_currency,
        )
    except DomainError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc

    if fmt == "csv":
        csv_text = render_annual_summary_csv(summary)
        return Response(
            content=csv_text.encode("utf-8"),
            media_type="text/csv; charset=utf-8",
            headers={
                "Content-Disposition": (
                    f'attachment; filename="pocketledger-annual-{summary.year}.csv"'
                )
            },
        )

    payload = AnnualSummaryResponse.model_validate(summary).model_dump_json(indent=2)
    return Response(
        content=payload.encode("utf-8"),
        media_type="application/json; charset=utf-8",
        headers={
            "Content-Disposition": (
                f'attachment; filename="pocketledger-annual-{summary.year}.json"'
            )
        },
    )
