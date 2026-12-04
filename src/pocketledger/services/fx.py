"""Application service layer for cached, manual, and on-demand public FX rate snapshots."""

import http.client
import json
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import UTC, date, datetime
from decimal import Decimal
from typing import Protocol

from sqlalchemy import select
from sqlalchemy.orm import Session

from pocketledger.db.models import ExchangeRate
from pocketledger.domain.errors import NotFoundError, ValidationError
from pocketledger.domain.fx import (
    DEFAULT_HKD_RATES,
    ONE_RATE,
    SUPPORTED_CURRENCIES,
    SUPPORTED_CURRENCY_CODES,
    convert_amount,
    derive_cross_rate,
    normalize_currency,
    quantize_rate,
)
from pocketledger.domain.money import ZERO, quantize_money

_PUBLIC_ER_API_HOST = "open.er-api.com"
_PUBLIC_ER_API_PATH = "/v6/latest/{base_currency}"
_COINBASE_API_HOST = "api.coinbase.com"
_COINBASE_API_PATH = "/v2/exchange-rates?currency={base_currency}"


@dataclass(frozen=True, slots=True)
class ExchangeRateView:
    """Persisted exchange rate snapshot (`1 from_currency = rate to_currency`)."""

    id: int
    from_currency: str
    to_currency: str
    rate: Decimal
    as_of_date: date
    source: str
    updated_at: datetime


@dataclass(frozen=True, slots=True)
class CurrencyConversionItem:
    """Single target currency row in the multi-currency FX calculator."""

    currency: str
    label: str
    name_zh: str
    rate: Decimal
    converted_amount: Decimal


@dataclass(frozen=True, slots=True)
class FxRateMeta:
    """Summary metadata about currently cached FX rate snapshots."""

    latest_as_of_date: date | None
    latest_source: str | None
    rate_count: int


@dataclass(frozen=True, slots=True)
class FxAutoRefreshResult:
    """Outcome of a silent or user-triggered FX rate auto-refresh attempt."""

    refreshed: bool
    changed: bool
    status: str
    rate_count: int
    latest_as_of_date: date | None
    latest_source: str | None
    message: str


class FxRateFetcher(Protocol):
    """Protocol for pluggable public FX rate providers."""

    def fetch_rates_to_base(self, base_currency: str) -> tuple[date, dict[str, Decimal]]:
        """Return `(as_of_date, {foreign_currency: 1_foreign_in_base})` without sending user PII."""
        ...


class OpenErApiFetcher:
    """Privacy-safe public FX fetcher sending only the base currency ISO code."""

    def __init__(self, *, timeout_seconds: float = 5.0) -> None:
        self._timeout = timeout_seconds

    def fetch_rates_to_base(self, base_currency: str) -> tuple[date, dict[str, Decimal]]:
        norm_base = normalize_currency(base_currency)
        path = _PUBLIC_ER_API_PATH.format(base_currency=norm_base)
        conn: http.client.HTTPSConnection | None = None
        try:
            conn = http.client.HTTPSConnection(_PUBLIC_ER_API_HOST, timeout=self._timeout)
            conn.request("GET", path, headers={"User-Agent": "PocketLedger/0.1"})
            resp = conn.getresponse()
            if resp.status != 200:
                raise ValidationError(f"外部匯率服務回應異常（HTTP {resp.status}）。")
            raw_text = resp.read().decode("utf-8")
        except ValidationError:
            raise
        except (http.client.HTTPException, TimeoutError, OSError, UnicodeDecodeError) as exc:
            raise ValidationError("無法連線取得最新匯率，請稍後再試或改用手動設定。") from exc
        finally:
            if conn is not None:
                conn.close()

        try:
            data = json.loads(raw_text, parse_float=Decimal)
        except json.JSONDecodeError as exc:
            raise ValidationError("外部匯率回應格式無效。") from exc

        if not isinstance(data, dict) or data.get("result") != "success":
            raise ValidationError("外部匯率服務暫時無法使用。")

        raw_rates = data.get("rates")
        if not isinstance(raw_rates, dict):
            raise ValidationError("外部匯率回應缺少有效 rates 欄位。")

        rates_to_base: dict[str, Decimal] = {}
        for code, val in raw_rates.items():
            if not isinstance(code, str) or code.upper() not in SUPPORTED_CURRENCY_CODES:
                continue
            if code.upper() == norm_base or isinstance(val, bool) or val is None:
                continue
            try:
                per_base = quantize_rate(val if isinstance(val, Decimal | int | str) else str(val))
                # Provider returns 1 base = X foreign; invert to store 1 foreign = Y base
                rates_to_base[code.upper()] = quantize_rate(ONE_RATE / per_base)
            except (TypeError, ValueError, ZeroDivisionError):
                continue

        if not rates_to_base:
            raise ValidationError("外部匯率回應中沒有可用的貨幣匯率。")

        return date.today(), rates_to_base


def _invert_rates_map(raw_rates: dict[object, object], *, norm_base: str) -> dict[str, Decimal]:
    rates_to_base: dict[str, Decimal] = {}
    for code, val in raw_rates.items():
        if not isinstance(code, str) or code.upper() not in SUPPORTED_CURRENCY_CODES:
            continue
        if code.upper() == norm_base or isinstance(val, bool) or val is None:
            continue
        try:
            per_base = quantize_rate(val if isinstance(val, Decimal | int | str) else str(val))
            # Provider returns 1 base = X foreign; invert to store 1 foreign = Y base
            rates_to_base[code.upper()] = quantize_rate(ONE_RATE / per_base)
        except (TypeError, ValueError, ZeroDivisionError):
            continue
    return rates_to_base


class CoinbaseFxFetcher:
    """Primary real-time FX fetcher using Coinbase v2 exchange-rates (zero PII, zero API key)."""

    def __init__(self, *, timeout_seconds: float = 5.0) -> None:
        self._timeout = timeout_seconds

    def fetch_rates_to_base(self, base_currency: str) -> tuple[date, dict[str, Decimal]]:
        norm_base = normalize_currency(base_currency)
        path = _COINBASE_API_PATH.format(base_currency=norm_base)
        conn: http.client.HTTPSConnection | None = None
        try:
            conn = http.client.HTTPSConnection(_COINBASE_API_HOST, timeout=self._timeout)
            conn.request("GET", path, headers={"User-Agent": "PocketLedger/0.1"})
            resp = conn.getresponse()
            if resp.status != 200:
                raise ValidationError(f"即時匯率服務回應異常（HTTP {resp.status}）。")
            raw_text = resp.read().decode("utf-8")
        except ValidationError:
            raise
        except (http.client.HTTPException, TimeoutError, OSError, UnicodeDecodeError) as exc:
            raise ValidationError("無法連線取得即時匯率，將改用備援或快取匯率。") from exc
        finally:
            if conn is not None:
                conn.close()

        try:
            payload = json.loads(raw_text, parse_float=Decimal)
        except json.JSONDecodeError as exc:
            raise ValidationError("即時匯率回應格式無效。") from exc

        data = payload.get("data") if isinstance(payload, dict) else None
        raw_rates = data.get("rates") if isinstance(data, dict) else None
        if not isinstance(raw_rates, dict):
            raise ValidationError("即時匯率回應缺少有效 rates 欄位。")

        rates_to_base = _invert_rates_map(raw_rates, norm_base=norm_base)
        if not rates_to_base:
            raise ValidationError("即時匯率回應中沒有可用的貨幣匯率。")

        return date.today(), rates_to_base


class FallbackFxFetcher:
    """Try multiple FX fetchers in order and return the first successful snapshot."""

    def __init__(self, fetchers: Sequence[FxRateFetcher]) -> None:
        if not fetchers:
            raise ValueError("FallbackFxFetcher requires at least one fetcher.")
        self._fetchers = tuple(fetchers)

    def fetch_rates_to_base(self, base_currency: str) -> tuple[date, dict[str, Decimal]]:
        last_error: ValidationError | None = None
        for fetcher in self._fetchers:
            try:
                return fetcher.fetch_rates_to_base(base_currency)
            except ValidationError as exc:
                last_error = exc
        raise last_error or ValidationError("無法取得最新匯率，請稍後再試或手動設定。")


def get_default_fx_fetcher() -> FxRateFetcher:
    """Return dual-source FX fetcher: Coinbase real-time primary + open.er-api fallback."""
    return FallbackFxFetcher((CoinbaseFxFetcher(), OpenErApiFetcher()))


def _to_view(row: ExchangeRate) -> ExchangeRateView:
    return ExchangeRateView(
        id=row.id,
        from_currency=row.from_currency,
        to_currency=row.to_currency,
        rate=quantize_rate(row.rate),
        as_of_date=row.as_of_date,
        source=row.source,
        updated_at=row.updated_at,
    )


def seed_default_exchange_rates(
    db: Session,
    *,
    base_currency: str = "HKD",
    as_of_date: date | None = None,
) -> int:
    """Idempotently seed offline fallback exchange rates targeting `base_currency`."""
    norm_base = normalize_currency(base_currency)
    target_date = as_of_date or date.today()
    base_to_hkd = DEFAULT_HKD_RATES.get(norm_base)
    if base_to_hkd is None:
        return 0

    existing_froms = {
        str(code).upper()
        for code in db.execute(
            select(ExchangeRate.from_currency).where(ExchangeRate.to_currency == norm_base)
        ).scalars()
    }

    created = 0
    for code, code_to_hkd in DEFAULT_HKD_RATES.items():
        if code == norm_base or code in existing_froms:
            continue
        derived = code_to_hkd if norm_base == "HKD" else derive_cross_rate(code_to_hkd, base_to_hkd)
        db.add(
            ExchangeRate(
                from_currency=code,
                to_currency=norm_base,
                rate=derived,
                as_of_date=target_date,
                source="seed",
            )
        )
        existing_froms.add(code)
        created += 1

    if created > 0:
        db.commit()
    return created


def upsert_exchange_rate(
    db: Session,
    *,
    from_currency: str,
    to_currency: str,
    rate: Decimal,
    as_of_date: date | None = None,
    source: str = "manual",
) -> ExchangeRateView:
    """Create or update a dated exchange rate snapshot (`1 from_currency = rate to_currency`)."""
    norm_from = normalize_currency(from_currency)
    norm_to = normalize_currency(to_currency)
    try:
        q_rate = quantize_rate(rate)
    except (TypeError, ValueError) as exc:
        raise ValidationError("匯率必須為大於 0 的有效數值。") from exc

    if norm_from == norm_to and q_rate != ONE_RATE:
        raise ValidationError("相同貨幣之間的匯率必須為 1.000000。")

    cleaned_source = source.strip() or "manual"
    if len(cleaned_source) > 20:
        raise ValidationError("匯率來源標記不可超過 20 個字元。")

    target_date = as_of_date or date.today()
    existing = db.execute(
        select(ExchangeRate).where(
            ExchangeRate.from_currency == norm_from,
            ExchangeRate.to_currency == norm_to,
            ExchangeRate.as_of_date == target_date,
        )
    ).scalar_one_or_none()

    if existing is not None:
        existing.rate = q_rate
        existing.source = cleaned_source
        db.commit()
        db.refresh(existing)
        return _to_view(existing)

    row = ExchangeRate(
        from_currency=norm_from,
        to_currency=norm_to,
        rate=q_rate,
        as_of_date=target_date,
        source=cleaned_source,
    )
    db.add(row)
    db.commit()
    db.refresh(row)
    return _to_view(row)


def list_latest_exchange_rates(
    db: Session,
    *,
    to_currency: str = "HKD",
) -> list[ExchangeRateView]:
    """List the latest cached exchange rate per source currency targeting `to_currency`."""
    norm_to = normalize_currency(to_currency)
    rows = (
        db.execute(
            select(ExchangeRate)
            .where(ExchangeRate.to_currency == norm_to)
            .order_by(
                ExchangeRate.from_currency.asc(),
                ExchangeRate.as_of_date.desc(),
                ExchangeRate.id.desc(),
            )
        )
        .scalars()
        .all()
    )
    latest_by_from: dict[str, ExchangeRate] = {}
    for row in rows:
        if row.from_currency not in latest_by_from:
            latest_by_from[row.from_currency] = row
    return [_to_view(latest_by_from[key]) for key in sorted(latest_by_from)]


def _lookup_direct_rate(
    db: Session,
    *,
    from_currency: str,
    to_currency: str,
    target_date: date,
) -> Decimal | None:
    on_or_before = (
        db.execute(
            select(ExchangeRate.rate)
            .where(
                ExchangeRate.from_currency == from_currency,
                ExchangeRate.to_currency == to_currency,
                ExchangeRate.as_of_date <= target_date,
            )
            .order_by(ExchangeRate.as_of_date.desc(), ExchangeRate.id.desc())
        )
        .scalars()
        .first()
    )
    if on_or_before is not None:
        return quantize_rate(on_or_before)

    earliest = (
        db.execute(
            select(ExchangeRate.rate)
            .where(
                ExchangeRate.from_currency == from_currency,
                ExchangeRate.to_currency == to_currency,
            )
            .order_by(ExchangeRate.as_of_date.asc(), ExchangeRate.id.asc())
        )
        .scalars()
        .first()
    )
    return quantize_rate(earliest) if earliest is not None else None


def resolve_rate(
    db: Session,
    *,
    from_currency: str,
    to_currency: str,
    as_of_date: date | None = None,
) -> Decimal:
    """Resolve `1 from_currency = rate to_currency` via direct, inverse, or HKD cross-rate."""
    norm_from = normalize_currency(from_currency)
    norm_to = normalize_currency(to_currency)
    if norm_from == norm_to:
        return ONE_RATE

    target_date = as_of_date or date.today()
    direct = _lookup_direct_rate(
        db, from_currency=norm_from, to_currency=norm_to, target_date=target_date
    )
    if direct is not None:
        return direct

    inverse = _lookup_direct_rate(
        db, from_currency=norm_to, to_currency=norm_from, target_date=target_date
    )
    if inverse is not None:
        return quantize_rate(ONE_RATE / inverse)

    if norm_from != "HKD" and norm_to != "HKD":
        from_to_hkd = _lookup_direct_rate(
            db, from_currency=norm_from, to_currency="HKD", target_date=target_date
        )
        to_to_hkd = _lookup_direct_rate(
            db, from_currency=norm_to, to_currency="HKD", target_date=target_date
        )
        if from_to_hkd is not None and to_to_hkd is not None:
            return derive_cross_rate(from_to_hkd, to_to_hkd)

    raise NotFoundError(f"找不到 {norm_from} 兌 {norm_to} 的匯率快照，請先在設定頁手動新增。")


def refresh_exchange_rates(
    db: Session,
    *,
    base_currency: str = "HKD",
    fetcher: FxRateFetcher | None = None,
) -> list[ExchangeRateView]:
    """Fetch latest public FX rates into local snapshot storage and return updated table."""
    norm_base = normalize_currency(base_currency)
    active_fetcher = fetcher or get_default_fx_fetcher()
    as_of_date, rates = active_fetcher.fetch_rates_to_base(norm_base)
    for from_code, rate_val in rates.items():
        if normalize_currency(from_code) == norm_base:
            continue
        upsert_exchange_rate(
            db,
            from_currency=from_code,
            to_currency=norm_base,
            rate=rate_val,
            as_of_date=as_of_date,
            source="api",
        )
    return list_latest_exchange_rates(db, to_currency=norm_base)


def _as_utc(dt: datetime) -> datetime:
    return dt.replace(tzinfo=UTC) if dt.tzinfo is None else dt.astimezone(UTC)


def get_latest_fx_meta(
    db: Session,
    *,
    to_currency: str = "HKD",
) -> FxRateMeta:
    """Summarize the freshness and source of latest cached exchange rates."""
    rows = list_latest_exchange_rates(db, to_currency=to_currency)
    if not rows:
        return FxRateMeta(latest_as_of_date=None, latest_source=None, rate_count=0)
    latest_date = max(row.as_of_date for row in rows)
    sources = {row.source for row in rows}
    if "api" in sources:
        dominant_source = "api"
    elif "manual" in sources:
        dominant_source = "manual"
    else:
        dominant_source = "seed"
    return FxRateMeta(
        latest_as_of_date=latest_date,
        latest_source=dominant_source,
        rate_count=len(rows),
    )


def convert_to_all_currencies(
    db: Session,
    *,
    amount: Decimal,
    from_currency: str,
    base_currency: str = "HKD",
    as_of_date: date | None = None,
) -> list[CurrencyConversionItem]:
    """Convert an exact Decimal amount into every other supported currency."""
    seed_default_exchange_rates(db, base_currency=base_currency)
    q_amount = quantize_money(amount)
    if q_amount < ZERO:
        raise ValidationError("換算金額不可為負數。")

    norm_from = normalize_currency(from_currency)
    if norm_from not in SUPPORTED_CURRENCY_CODES:
        raise ValidationError(f"不支援的貨幣代碼：{norm_from}")

    items: list[CurrencyConversionItem] = []
    for code, label in SUPPORTED_CURRENCIES:
        if code == norm_from:
            continue
        rate = resolve_rate(
            db,
            from_currency=norm_from,
            to_currency=code,
            as_of_date=as_of_date,
        )
        converted = convert_amount(q_amount, rate)
        name_zh = label.split(" (", 1)[0]
        items.append(
            CurrencyConversionItem(
                currency=code,
                label=label,
                name_zh=name_zh,
                rate=rate,
                converted_amount=converted,
            )
        )
    return items


def auto_refresh_exchange_rates_if_stale(
    db: Session,
    *,
    base_currency: str = "HKD",
    fetcher: FxRateFetcher | None = None,
    force: bool = False,
    min_interval_seconds: int = 300,
    timeout_seconds: float = 2.5,
) -> FxAutoRefreshResult:
    """Refresh FX rates on page load/refresh with safe offline fallback."""
    norm_base = normalize_currency(base_currency)
    seed_default_exchange_rates(db, base_currency=norm_base)
    before_rows = list_latest_exchange_rates(db, to_currency=norm_base)
    before_rates = {row.from_currency: row.rate for row in before_rows}

    if not force:
        api_updated = [_as_utc(row.updated_at) for row in before_rows if row.source == "api"]
        if api_updated:
            newest_api = max(api_updated)
            elapsed = (datetime.now(UTC) - newest_api).total_seconds()
            if elapsed < min_interval_seconds:
                meta = get_latest_fx_meta(db, to_currency=norm_base)
                return FxAutoRefreshResult(
                    refreshed=False,
                    changed=False,
                    status="fresh",
                    rate_count=meta.rate_count,
                    latest_as_of_date=meta.latest_as_of_date,
                    latest_source=meta.latest_source,
                    message="目前已是最新快取匯率",
                )

    active_fetcher = fetcher or FallbackFxFetcher(
        (
            CoinbaseFxFetcher(timeout_seconds=timeout_seconds),
            OpenErApiFetcher(timeout_seconds=timeout_seconds),
        )
    )
    try:
        after_rows = refresh_exchange_rates(
            db,
            base_currency=norm_base,
            fetcher=active_fetcher,
        )
    except ValidationError:
        meta = get_latest_fx_meta(db, to_currency=norm_base)
        return FxAutoRefreshResult(
            refreshed=False,
            changed=False,
            status="offline_fallback",
            rate_count=meta.rate_count,
            latest_as_of_date=meta.latest_as_of_date,
            latest_source=meta.latest_source,
            message="離線快取匯率",
        )

    after_rates = {row.from_currency: row.rate for row in after_rows}
    changed = after_rates != before_rates
    meta = get_latest_fx_meta(db, to_currency=norm_base)
    return FxAutoRefreshResult(
        refreshed=True,
        changed=changed,
        status="updated",
        rate_count=meta.rate_count,
        latest_as_of_date=meta.latest_as_of_date,
        latest_source=meta.latest_source,
        message="已更新即時匯率",
    )
