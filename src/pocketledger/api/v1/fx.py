"""JSON REST API endpoints for multi-currency Exchange Rate snapshots and conversion."""

from datetime import date
from typing import Annotated, NoReturn, cast

from fastapi import APIRouter, Depends, HTTPException, Query, Request, status
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.session import get_db
from pocketledger.domain.errors import DomainError, NotFoundError, ValidationError
from pocketledger.domain.fx import convert_amount, normalize_currency
from pocketledger.domain.money import ZERO, quantize_money
from pocketledger.schemas.fx import (
    ExchangeConvertResponse,
    ExchangeRateResponse,
    ExchangeRateUpsert,
    FxAutoRefreshResponse,
)
from pocketledger.services import fx as fx_service

router = APIRouter(tags=["fx"])


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


def _raise_http_error(exc: DomainError) -> NoReturn:
    if isinstance(exc, NotFoundError):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from exc
    if isinstance(exc, ValidationError):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc
    raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc


@router.get(
    "/fx-rates",
    response_model=list[ExchangeRateResponse],
    summary="List latest cached Exchange Rate snapshots for a Base Currency",
)
def list_fx_rates_endpoint(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    base_currency: Annotated[str | None, Query()] = None,
) -> list[ExchangeRateResponse]:
    """List latest exchange rates targeting the requested Base Currency."""
    settings = _get_settings(request)
    target_base = base_currency or settings.default_currency
    try:
        rows = fx_service.list_latest_exchange_rates(db, to_currency=target_base)
    except DomainError as exc:
        _raise_http_error(exc)
    return [ExchangeRateResponse.model_validate(item) for item in rows]


@router.put(
    "/fx-rates",
    response_model=ExchangeRateResponse,
    summary="Create or update a manual Exchange Rate snapshot",
)
def upsert_fx_rate_endpoint(
    payload: ExchangeRateUpsert,
    db: Annotated[Session, Depends(get_db)],
) -> ExchangeRateResponse:
    """Create or update a dated 6-decimal manual FX rate snapshot."""
    try:
        updated = fx_service.upsert_exchange_rate(
            db,
            from_currency=payload.from_currency,
            to_currency=payload.to_currency,
            rate=payload.rate,
            as_of_date=payload.as_of_date,
            source="manual",
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return ExchangeRateResponse.model_validate(updated)


@router.get(
    "/fx-rates/convert",
    response_model=ExchangeConvertResponse,
    summary="Convert a Decimal amount between currencies using cached FX snapshots",
)
def convert_fx_endpoint(
    db: Annotated[Session, Depends(get_db)],
    amount: Annotated[str, Query()],
    from_currency: Annotated[str, Query()],
    to_currency: Annotated[str, Query()],
    as_of_date: Annotated[date | None, Query()] = None,
) -> ExchangeConvertResponse:
    """Convert an exact Decimal string amount using direct, inverse, or HKD cross-rates."""
    try:
        q_amount = quantize_money(amount)
        if q_amount < ZERO:
            raise ValidationError("換算金額不可為負數。")
        norm_from = normalize_currency(from_currency)
        norm_to = normalize_currency(to_currency)
        target_date = as_of_date or date.today()
        rate = fx_service.resolve_rate(
            db,
            from_currency=norm_from,
            to_currency=norm_to,
            as_of_date=target_date,
        )
        converted = convert_amount(q_amount, rate)
    except DomainError as exc:
        _raise_http_error(exc)
    except (ValueError, TypeError) as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="金額格式無效，請輸入正確數值。",
        ) from exc

    return ExchangeConvertResponse(
        amount=q_amount,
        from_currency=norm_from,
        to_currency=norm_to,
        rate=rate,
        converted_amount=converted,
        as_of_date=target_date,
    )


@router.post(
    "/fx-rates/refresh",
    response_model=list[ExchangeRateResponse],
    summary="Refresh cached Exchange Rates from public rate feed",
)
def refresh_fx_rates_endpoint(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    base_currency: Annotated[str | None, Query()] = None,
) -> list[ExchangeRateResponse]:
    """Fetch latest FX rates on demand without sending any user financial data."""
    settings = _get_settings(request)
    target_base = base_currency or settings.default_currency
    custom_fetcher = cast(
        fx_service.FxRateFetcher | None,
        getattr(request.app.state, "fx_fetcher", None),
    )
    try:
        rows = fx_service.refresh_exchange_rates(
            db,
            base_currency=target_base,
            fetcher=custom_fetcher,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return [ExchangeRateResponse.model_validate(item) for item in rows]


@router.post(
    "/fx-rates/auto-refresh",
    response_model=FxAutoRefreshResponse,
    summary="Auto-refresh cached Exchange Rates on page reload with offline fallback",
)
def auto_refresh_fx_rates_endpoint(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    base_currency: Annotated[str | None, Query()] = None,
    force: Annotated[bool, Query()] = False,
) -> FxAutoRefreshResponse:
    """Refresh public FX rates without failing when offline."""
    settings = _get_settings(request)
    target_base = base_currency or settings.default_currency
    custom_fetcher = cast(
        fx_service.FxRateFetcher | None,
        getattr(request.app.state, "fx_fetcher", None),
    )
    try:
        result = fx_service.auto_refresh_exchange_rates_if_stale(
            db,
            base_currency=target_base,
            fetcher=custom_fetcher,
            force=force,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return FxAutoRefreshResponse(
        refreshed=result.refreshed,
        changed=result.changed,
        status=result.status,
        rate_count=result.rate_count,
        latest_as_of_date=result.latest_as_of_date,
        latest_source=result.latest_source,
        message=result.message,
    )
