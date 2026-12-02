"""Unit and integration tests for Net Worth history, multi-month analytics, and export."""

import csv
import io
import json
import re
from datetime import date, timedelta
from decimal import Decimal

import pytest
from fastapi.testclient import TestClient

from pocketledger.domain.analytics import (
    CurrencyHolding,
    build_annual_summary,
    build_monthly_comparison,
    build_net_worth_trend,
    parse_months_range,
    parse_year_param,
    render_annual_summary_csv,
)
from pocketledger.domain.errors import ValidationError

EXTERNAL_URL_RE = re.compile(r"""https?://""", re.IGNORECASE)


def test_analytics_domain_validation_and_svg_geometry() -> None:
    assert parse_months_range(None) == 6
    assert parse_months_range(6) == 6
    assert parse_months_range(12) == 12
    with pytest.raises(ValidationError):
        parse_months_range(9)

    assert parse_year_param(None, today=date(2026, 5, 1)) == 2026
    with pytest.raises(ValidationError):
        parse_year_param(1899)
    with pytest.raises(ValidationError):
        parse_year_param(2101)

    flat = build_net_worth_trend(
        "HKD",
        6,
        [("2026-01", Decimal("0"), Decimal("0")), ("2026-02", Decimal("0"), Decimal("0"))],
        [],
    )
    assert flat.change_amount == Decimal("0.00")
    assert flat.change_percentage is None
    assert flat.points[0].svg_y == Decimal("65.0")
    assert flat.points[1].svg_y == Decimal("65.0")

    holdings = [
        CurrencyHolding(
            currency="HKD",
            native_balance=Decimal("900.00"),
            base_balance=Decimal("900.00"),
            assets_base=Decimal("1000.00"),
            liabilities_base=Decimal("100.00"),
            account_count=2,
        )
    ]
    trend = build_net_worth_trend(
        "HKD",
        6,
        [
            ("2026-01", Decimal("1000.00"), Decimal("200.00")),
            ("2026-02", Decimal("1300.00"), Decimal("100.00")),
        ],
        holdings,
    )
    assert trend.current_assets == Decimal("1300.00")
    assert trend.current_liabilities == Decimal("100.00")
    assert trend.current_net_worth == Decimal("1200.00")
    assert trend.change_amount == Decimal("400.00")
    assert trend.change_percentage == Decimal("50.0")
    assert trend.points[0].svg_x == Decimal("16.0")
    assert trend.points[0].svg_y == Decimal("116.0")
    assert trend.points[1].svg_x == Decimal("304.0")
    assert trend.points[1].svg_y == Decimal("14.0")
    assert trend.polyline_points == "16.0,116.0 304.0,14.0"
    assert trend.area_points == "16.0,116.0 16.0,116.0 304.0,14.0 304.0,116.0"

    comp = build_monthly_comparison(
        "HKD",
        6,
        [
            ("2026-01", Decimal("10000.00"), Decimal("5000.00")),
            ("2026-02", Decimal("0.00"), Decimal("2500.00")),
        ],
    )
    assert comp.total_income == Decimal("10000.00")
    assert comp.total_expenses == Decimal("7500.00")
    assert comp.average_monthly_expense == Decimal("3750.00")
    assert comp.points[0].income_bar_height == Decimal("100.0")
    assert comp.points[0].expense_bar_height == Decimal("50.0")
    assert comp.points[1].income_bar_height == Decimal("0.0")

    zero_income_annual = build_annual_summary(
        2026,
        "HKD",
        [(f"2026-{m:02d}", Decimal("0"), Decimal("100.00")) for m in range(1, 13)],
        [(1, "餐飲", Decimal("1200.00"))],
    )
    assert zero_income_annual.savings_rate is None
    assert zero_income_annual.net_savings == Decimal("-1200.00")

    annual = build_annual_summary(
        2026,
        "HKD",
        [("2026-01", Decimal("20000.00"), Decimal("8000.00"))]
        + [(f"2026-{m:02d}", Decimal("0"), Decimal("0")) for m in range(2, 13)],
        [(1, "餐飲", Decimal("8000.00"))],
    )
    assert annual.savings_rate == Decimal("60.0")
    csv_text = render_annual_summary_csv(annual)
    assert csv_text.startswith("\ufeff")
    rows = list(csv.reader(io.StringIO(csv_text.lstrip("\ufeff"))))
    assert ["PocketLedger 年度財務摘要"] in rows
    assert ["年份", "2026"] in rows
    assert ["儲蓄率(%)", "60.0"] in rows
    assert ["2026-01", "20000.00", "8000.00", "12000.00"] in rows
    assert ["餐飲", "8000.00", "100.0"] in rows


def _create_account(
    client: TestClient,
    *,
    name: str,
    account_type: str,
    currency: str,
    initial_balance: str,
) -> int:
    resp = client.post(
        "/api/v1/accounts",
        json={
            "name": name,
            "account_type": account_type,
            "currency": currency,
            "initial_balance": initial_balance,
        },
    )
    assert resp.status_code == 201, resp.text
    return int(resp.json()["id"])


def test_analytics_api_net_worth_comparison_and_export(client: TestClient) -> None:
    today = date.today()
    this_month_day = today
    prev_month_end = today.replace(day=1) - timedelta(days=1)
    prev_month_day = prev_month_end.replace(day=10)
    prev_month_key = prev_month_day.strftime("%Y-%m")
    this_month_key = this_month_day.strftime("%Y-%m")
    target_year = today.year

    # Seed historical dated USD -> HKD snapshots so historical month-end values differ
    r_prev = client.put(
        "/api/v1/fx-rates",
        json={
            "from_currency": "USD",
            "to_currency": "HKD",
            "rate": "7.750000",
            "as_of_date": prev_month_day.isoformat(),
        },
    )
    assert r_prev.status_code == 200, r_prev.text
    r_curr = client.put(
        "/api/v1/fx-rates",
        json={
            "from_currency": "USD",
            "to_currency": "HKD",
            "rate": "7.800000",
            "as_of_date": this_month_day.isoformat(),
        },
    )
    assert r_curr.status_code == 200, r_curr.text

    hkd_cash_id = _create_account(
        client, name="港幣現金", account_type="cash", currency="HKD", initial_balance="1000.00"
    )
    usd_bank_id = _create_account(
        client, name="美元戶口", account_type="bank", currency="USD", initial_balance="100.00"
    )
    card_id = _create_account(
        client,
        name="信用卡",
        account_type="credit_card",
        currency="HKD",
        initial_balance="0.00",
    )

    categories = client.get("/api/v1/categories").json()
    food_id = next(c["id"] for c in categories if c["name"] == "餐飲")
    salary_id = next(c["id"] for c in categories if c["name"] == "薪資")

    # Previous month: Salary +2000 HKD to cash, Expense 300 HKD on credit card (creates liability)
    assert (
        client.post(
            "/api/v1/transactions",
            json={
                "account_id": hkd_cash_id,
                "category_id": salary_id,
                "transaction_type": "income",
                "amount": "2000.00",
                "occurred_on": prev_month_day.isoformat(),
                "note": "月薪",
            },
        ).status_code
        == 201
    )
    assert (
        client.post(
            "/api/v1/transactions",
            json={
                "account_id": card_id,
                "category_id": food_id,
                "transaction_type": "expense",
                "amount": "300.00",
                "occurred_on": prev_month_day.isoformat(),
                "note": "聚餐",
            },
        ).status_code
        == 201
    )

    # Current month: Transfer 780 HKD -> 100 USD (excluded from income/expense bars!)
    # Plus USD expense 10.00 (= 78.00 HKD at 7.80)
    assert (
        client.post(
            "/api/v1/transactions",
            json={
                "account_id": hkd_cash_id,
                "to_account_id": usd_bank_id,
                "transaction_type": "transfer",
                "amount": "780.00",
                "to_amount": "100.00",
                "occurred_on": this_month_day.isoformat(),
                "note": "換匯",
            },
        ).status_code
        == 201
    )
    assert (
        client.post(
            "/api/v1/transactions",
            json={
                "account_id": usd_bank_id,
                "category_id": food_id,
                "transaction_type": "expense",
                "amount": "10.00",
                "occurred_on": this_month_day.isoformat(),
                "note": "美元餐飲",
            },
        ).status_code
        == 201
    )

    # Invalid months query rejected
    bad_months = client.get("/api/v1/analytics/overview", params={"months": 9})
    assert bad_months.status_code == 400

    overview_resp = client.get("/api/v1/analytics/overview", params={"months": 6})
    assert overview_resp.status_code == 200, overview_resp.text
    overview = overview_resp.json()
    assert overview["currency"] == "HKD"
    assert overview["months"] == 6

    nw = overview["net_worth"]
    # Current holdings: HKD cash = 1000+2000-780 = 2220; USD bank = (100+100-10)*7.80 = 1482;
    # Card liability = 300 -> Assets 3702.00, Liabilities 300.00, Net Worth 3402.00
    assert nw["current_assets"] == "3702.00"
    assert nw["current_liabilities"] == "300.00"
    assert nw["current_net_worth"] == "3402.00"
    assert len(nw["points"]) == 6

    points_by_month = {pt["month"]: pt for pt in nw["points"]}
    # Previous month end: HKD cash = 3000, USD bank = 100*7.75 = 775, Card = -300 -> NW = 3475.00
    assert points_by_month[prev_month_key]["assets"] == "3775.00"
    assert points_by_month[prev_month_key]["liabilities"] == "300.00"
    assert points_by_month[prev_month_key]["net_worth"] == "3475.00"
    assert points_by_month[this_month_key]["net_worth"] == "3402.00"

    holdings = {item["currency"]: item for item in nw["currency_breakdown"]}
    assert holdings["HKD"]["native_balance"] == "1920.00"
    assert holdings["HKD"]["account_count"] == 2
    assert holdings["USD"]["native_balance"] == "190.00"
    assert holdings["USD"]["base_balance"] == "1482.00"
    assert holdings["USD"]["account_count"] == 1

    # Transfer is excluded from multi-month income/expense bars
    comp = overview["monthly_comparison"]
    comp_by_month = {pt["month"]: pt for pt in comp["points"]}
    assert comp_by_month[prev_month_key]["income"] == "2000.00"
    assert comp_by_month[prev_month_key]["expenses"] == "300.00"
    assert comp_by_month[this_month_key]["income"] == "0.00"
    assert comp_by_month[this_month_key]["expenses"] == "78.00"

    # 12-month window supported
    overview_12 = client.get("/api/v1/analytics/overview", params={"months": 12})
    assert overview_12.status_code == 200
    assert len(overview_12.json()["net_worth"]["points"]) == 12

    # Annual summary
    annual_resp = client.get("/api/v1/analytics/annual", params={"year": target_year})
    assert annual_resp.status_code == 200, annual_resp.text
    annual = annual_resp.json()
    assert annual["year"] == target_year
    assert len(annual["monthly_points"]) == 12
    expected_expenses = (
        Decimal("378.00") if prev_month_day.year == target_year else Decimal("78.00")
    )
    assert Decimal(annual["total_expenses"]) == expected_expenses
    assert annual["category_breakdown"][0]["category_name"] == "餐飲"

    # Export CSV & JSON
    csv_resp = client.get("/api/v1/analytics/export", params={"year": target_year, "format": "csv"})
    assert csv_resp.status_code == 200
    assert csv_resp.headers["content-type"].startswith("text/csv")
    assert (
        csv_resp.headers["content-disposition"]
        == f'attachment; filename="pocketledger-annual-{target_year}.csv"'
    )
    assert csv_resp.content.startswith(b"\xef\xbb\xbf")
    csv_body = csv_resp.content.decode("utf-8-sig")
    assert "PocketLedger 年度財務摘要" in csv_body
    assert "餐飲" in csv_body

    json_resp = client.get(
        "/api/v1/analytics/export", params={"year": target_year, "format": "json"}
    )
    assert json_resp.status_code == 200
    assert json_resp.headers["content-type"].startswith("application/json")
    assert (
        json_resp.headers["content-disposition"]
        == f'attachment; filename="pocketledger-annual-{target_year}.json"'
    )
    exported_json = json.loads(json_resp.content.decode("utf-8"))
    assert exported_json["year"] == target_year
    assert exported_json["total_expenses"] == annual["total_expenses"]

    bad_export = client.get("/api/v1/analytics/export", params={"format": "xlsx"})
    assert bad_export.status_code == 400


def test_pwa_analytics_page_charts_navigation_and_zero_cdn(client: TestClient) -> None:
    _create_account(
        client, name="現金錢包", account_type="cash", currency="HKD", initial_balance="5000.00"
    )
    _create_account(
        client, name="美元戶口", account_type="bank", currency="USD", initial_balance="200.00"
    )
    categories = client.get("/api/v1/categories").json()
    food_id = next(c["id"] for c in categories if c["name"] == "餐飲")
    accounts = client.get("/api/v1/accounts").json()
    hkd_id = next(a["id"] for a in accounts if a["currency"] == "HKD")

    client.post(
        "/api/v1/transactions",
        json={
            "account_id": hkd_id,
            "category_id": food_id,
            "transaction_type": "expense",
            "amount": "120.00",
            "occurred_on": date.today().isoformat(),
            "note": "麵包早餐",
        },
    )

    home_resp = client.get("/")
    assert home_resp.status_code == 200
    assert 'href="/analytics"' in home_resp.text
    assert "淨資產與年度報表" in home_resp.text

    page_resp = client.get("/analytics")
    assert page_resp.status_code == 200
    assert not EXTERNAL_URL_RE.search(page_resp.text)
    assert "目前淨資產" in page_resp.text
    assert "多幣別資產分佈" in page_resp.text
    assert "<polyline" in page_resp.text
    assert "<polygon" in page_resp.text
    assert "<rect" in page_resp.text
    assert "HKD" in page_resp.text
    assert "USD" in page_resp.text
    assert "匯出年度 CSV" in page_resp.text
    assert "匯出年度 JSON" in page_resp.text
    assert "/api/v1/analytics/export" in page_resp.text

    year = date.today().year
    partial_resp = client.get("/analytics/panel", params={"months": 12, "year": year})
    assert partial_resp.status_code == 200
    assert not EXTERNAL_URL_RE.search(partial_resp.text)
    assert "近 12 個月" in partial_resp.text
    assert f"{year} 年度總結" in partial_resp.text
    assert "餐飲" in partial_resp.text
