"""Unit and integration tests for multi-currency FX rates domain, service, and API."""

from datetime import date, timedelta
from decimal import Decimal
from typing import cast

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session

from pocketledger.db.session import create_db_engine, create_session_factory
from pocketledger.domain.errors import NotFoundError, ValidationError
from pocketledger.domain.fx import (
    DEFAULT_HKD_RATES,
    ONE_RATE,
    convert_amount,
    derive_cross_rate,
    normalize_currency,
    quantize_rate,
)
from pocketledger.services import backup as backup_service
from pocketledger.services import categories as category_service
from pocketledger.services import demo as demo_service
from pocketledger.services import fx as fx_service


class _FakeFxFetcher:
    """Offline deterministic FX fetcher returning canned rates without network calls."""

    def __init__(self, as_of_date: date, rates: dict[str, Decimal]) -> None:
        self.as_of_date = as_of_date
        self.rates = rates
        self.requested_bases: list[str] = []

    def fetch_rates_to_base(self, base_currency: str) -> tuple[date, dict[str, Decimal]]:
        self.requested_bases.append(base_currency)
        return self.as_of_date, dict(self.rates)


def _open_session(test_db_url: str) -> Session:
    engine = create_db_engine(test_db_url)
    factory = create_session_factory(engine)
    return factory()


def test_fx_domain_quantization_validation_and_math() -> None:
    """Verify 6-dp Decimal quantization, float rejection, and cross-rate math."""
    assert normalize_currency(" usd ") == "USD"
    with pytest.raises(ValidationError):
        normalize_currency("HK")
    with pytest.raises(ValidationError):
        normalize_currency("123")

    assert quantize_rate("7.7812345") == Decimal("7.781235")
    assert quantize_rate(8) == Decimal("8.000000")

    with pytest.raises(TypeError):
        quantize_rate(7.78)  # type: ignore[arg-type]
    with pytest.raises(TypeError):
        quantize_rate(True)
    with pytest.raises(ValueError):
        quantize_rate("0")
    with pytest.raises(ValueError):
        quantize_rate("-1.5")

    assert convert_amount(Decimal("100.00"), Decimal("7.780000")) == Decimal("778.00")
    assert convert_amount(Decimal("1000.00"), Decimal("0.052345")) == Decimal("52.35")

    # 1 USD = 7.78 HKD and 1 JPY = 0.052 HKD -> 1 USD ≈ 149.615385 JPY
    usd_to_jpy = derive_cross_rate(Decimal("7.780000"), Decimal("0.052000"))
    assert usd_to_jpy == Decimal("149.615385")


def test_fx_service_seeding_historical_lookup_triangulation_and_backup(test_db_url: str) -> None:
    """Verify idempotent seed, dated snapshots, inverse/cross lookup, refresh, and backup."""
    db = _open_session(test_db_url)
    try:
        category_service.seed_default_categories(db)
        first_seed = fx_service.seed_default_exchange_rates(db, base_currency="HKD")
        second_seed = fx_service.seed_default_exchange_rates(db, base_currency="HKD")
        assert first_seed == len(DEFAULT_HKD_RATES) - 1
        assert second_seed == 0

        assert fx_service.resolve_rate(db, from_currency="HKD", to_currency="HKD") == ONE_RATE

        today = date.today()
        older = today - timedelta(days=60)
        newer = today - timedelta(days=15)
        mid_lookup = today - timedelta(days=40)
        recent_lookup = today - timedelta(days=1)

        # Upsert two dated USD->HKD snapshots and verify as_of_date lookup
        fx_service.upsert_exchange_rate(
            db,
            from_currency="USD",
            to_currency="HKD",
            rate=Decimal("7.750000"),
            as_of_date=older,
            source="manual",
        )
        fx_service.upsert_exchange_rate(
            db,
            from_currency="USD",
            to_currency="HKD",
            rate=Decimal("7.810000"),
            as_of_date=newer,
            source="manual",
        )
        assert fx_service.resolve_rate(
            db,
            from_currency="USD",
            to_currency="HKD",
            as_of_date=mid_lookup,
        ) == Decimal("7.750000")
        assert fx_service.resolve_rate(
            db,
            from_currency="USD",
            to_currency="HKD",
            as_of_date=recent_lookup,
        ) == Decimal("7.810000")

        # Inverse lookup HKD -> USD uses 1 / 7.810000
        inv = fx_service.resolve_rate(
            db,
            from_currency="HKD",
            to_currency="USD",
            as_of_date=recent_lookup,
        )
        assert inv == quantize_rate(ONE_RATE / Decimal("7.810000"))

        # Cross triangulation USD -> JPY via HKD
        jpy_rate = fx_service.resolve_rate(
            db,
            from_currency="USD",
            to_currency="JPY",
            as_of_date=recent_lookup,
        )
        expected_cross = derive_cross_rate(Decimal("7.810000"), DEFAULT_HKD_RATES["JPY"])
        assert jpy_rate == expected_cross

        with pytest.raises(NotFoundError):
            fx_service.resolve_rate(db, from_currency="CHF", to_currency="HKD")

        # Refresh via pluggable fetcher without real network
        fake = _FakeFxFetcher(
            today,
            {"USD": Decimal("7.795000"), "JPY": Decimal("0.053100")},
        )
        refreshed = fx_service.refresh_exchange_rates(db, base_currency="HKD", fetcher=fake)
        assert fake.requested_bases == ["HKD"]
        by_code = {row.from_currency: row for row in refreshed}
        assert by_code["USD"].rate == Decimal("7.795000")
        assert by_code["USD"].source == "api"

        # Backup export & restore preserves exchange_rates snapshots cleanly
        backup_payload = backup_service.export_backup_payload(db)
        demo_service.clear_all_data_to_default(db)
        summary = backup_service.restore_backup_payload(db, backup_payload)
        assert summary.exchange_rates_restored >= len(DEFAULT_HKD_RATES) - 1
        assert fx_service.resolve_rate(
            db,
            from_currency="USD",
            to_currency="HKD",
            as_of_date=today,
        ) == Decimal("7.795000")
    finally:
        db.close()


def test_fx_api_endpoints_list_upsert_convert_and_refresh(client: TestClient) -> None:
    """Verify /api/v1/fx-rates* REST endpoints enforce Decimal inputs and work offline."""
    list_resp = client.get("/api/v1/fx-rates")
    assert list_resp.status_code == 200
    rates_map = {item["from_currency"]: item for item in list_resp.json()}
    assert "USD" in rates_map
    assert "JPY" in rates_map

    # Reject float input per monetary precision guardrail
    float_put = client.put(
        "/api/v1/fx-rates",
        json={"from_currency": "USD", "to_currency": "HKD", "rate": 7.79},
    )
    assert float_put.status_code == 422

    today = date.today()
    today_iso = today.isoformat()

    # Valid Decimal string upsert succeeds
    put_resp = client.put(
        "/api/v1/fx-rates",
        json={
            "from_currency": "USD",
            "to_currency": "HKD",
            "rate": "7.805000",
            "as_of_date": today_iso,
        },
    )
    assert put_resp.status_code == 200
    assert put_resp.json()["rate"] == "7.805000"
    assert put_resp.json()["source"] == "manual"

    convert_resp = client.get(
        "/api/v1/fx-rates/convert",
        params={
            "amount": "100.00",
            "from_currency": "USD",
            "to_currency": "HKD",
            "as_of_date": today_iso,
        },
    )
    assert convert_resp.status_code == 200
    conv = convert_resp.json()
    assert conv["rate"] == "7.805000"
    assert conv["converted_amount"] == "780.50"

    app = cast(FastAPI, client.app)
    app.state.fx_fetcher = _FakeFxFetcher(
        today,
        {"USD": Decimal("7.777000"), "SGD": Decimal("5.820000")},
    )
    refresh_resp = client.post("/api/v1/fx-rates/refresh")
    assert refresh_resp.status_code == 200
    refreshed_map = {item["from_currency"]: item for item in refresh_resp.json()}
    assert refreshed_map["USD"]["rate"] == "7.777000"
    assert refreshed_map["USD"]["source"] == "api"
    assert refreshed_map["SGD"]["rate"] == "5.820000"


class _FailingFxFetcher:
    def __init__(self, msg: str) -> None:
        self.msg = msg

    def fetch_rates_to_base(self, base_currency: str) -> tuple[date, dict[str, Decimal]]:
        _ = base_currency
        raise ValidationError(self.msg)


def test_fallback_fx_fetcher_and_rate_inversion() -> None:
    """Verify dual-source FallbackFxFetcher falls back cleanly and inverts rates."""
    backup_fetcher = _FakeFxFetcher(date(2026, 12, 2), {"USD": Decimal("7.790000")})
    chain = fx_service.FallbackFxFetcher((_FailingFxFetcher("primary down"), backup_fetcher))
    fetched_date, rates = chain.fetch_rates_to_base("HKD")
    assert fetched_date == date(2026, 12, 2)
    assert rates["USD"] == Decimal("7.790000")
    assert backup_fetcher.requested_bases == ["HKD"]

    all_fail = fx_service.FallbackFxFetcher(
        (_FailingFxFetcher("err 1"), _FailingFxFetcher("err 2"))
    )
    with pytest.raises(ValidationError, match="err 2"):
        all_fail.fetch_rates_to_base("HKD")

    inverted = fx_service._invert_rates_map(
        {"USD": "0.128500", "JPY": "20.000000", "HKD": "1.0", "XYZ": "99"},
        norm_base="HKD",
    )
    assert inverted["JPY"] == Decimal("0.050000")
    assert inverted["USD"] == quantize_rate(ONE_RATE / Decimal("0.128500"))
    assert "HKD" not in inverted
    assert "XYZ" not in inverted
