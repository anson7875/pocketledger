"""Integration tests for multi-currency Accounts, Transfers, Overview, and Settings FX UI."""

import re
from datetime import date, timedelta
from decimal import Decimal
from typing import cast

from fastapi import FastAPI
from fastapi.testclient import TestClient

from pocketledger.domain.errors import ValidationError
from pocketledger.web.icons import resolve_category_icon_name

EXTERNAL_URL_RE = re.compile(r"https?://", re.IGNORECASE)


class _FakeFxFetcher:
    def __init__(self, as_of_date: date, rates: dict[str, Decimal]) -> None:
        self.as_of_date = as_of_date
        self.rates = rates

    def fetch_rates_to_base(self, base_currency: str) -> tuple[date, dict[str, Decimal]]:
        _ = base_currency
        return self.as_of_date, dict(self.rates)


class _FailingFxFetcher:
    def fetch_rates_to_base(self, base_currency: str) -> tuple[date, dict[str, Decimal]]:
        _ = base_currency
        raise ValidationError("模擬離線狀態")


def test_multi_currency_accounts_cross_transfers_and_frozen_overview(client: TestClient) -> None:
    """Verify multi-currency Accounts, Transfers, frozen FX snapshots, and Overview."""
    today = date.today()
    today_iso = today.isoformat()
    tomorrow_iso = (today + timedelta(days=1)).isoformat()
    month_key = today.strftime("%Y-%m")

    # Set deterministic USD->HKD = 7.800000 and JPY->HKD = 0.050000
    assert (
        client.put(
            "/api/v1/fx-rates",
            json={
                "from_currency": "USD",
                "to_currency": "HKD",
                "rate": "7.800000",
                "as_of_date": today_iso,
            },
        ).status_code
        == 200
    )
    assert (
        client.put(
            "/api/v1/fx-rates",
            json={
                "from_currency": "JPY",
                "to_currency": "HKD",
                "rate": "0.050000",
                "as_of_date": today_iso,
            },
        ).status_code
        == 200
    )

    # Create HKD Cash, JPY Cash, and USD Bank Accounts
    hkd_acc = client.post(
        "/api/v1/accounts",
        json={
            "name": "港幣錢包",
            "account_type": "cash",
            "currency": "HKD",
            "initial_balance": "1000.00",
            "is_default": True,
        },
    ).json()
    jpy_acc = client.post(
        "/api/v1/accounts",
        json={
            "name": "日本旅遊現金",
            "account_type": "cash",
            "currency": "JPY",
            "initial_balance": "10000.00",
        },
    ).json()
    usd_acc = client.post(
        "/api/v1/accounts",
        json={
            "name": "美元儲蓄",
            "account_type": "bank",
            "currency": "USD",
            "initial_balance": "100.00",
        },
    ).json()

    food_cat_id = next(
        c
        for c in client.get("/api/v1/categories?category_type=expense").json()
        if c["name"] == "餐飲"
    )["id"]

    # Record a JPY Expense (2000 JPY @ 0.05 = 100.00 HKD)
    jpy_tx = client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "expense",
            "account_id": jpy_acc["id"],
            "category_id": food_cat_id,
            "amount": "2000.00",
            "occurred_on": today_iso,
            "note": "拉麵晚餐",
        },
    )
    assert jpy_tx.status_code == 201
    jpy_tx_data = jpy_tx.json()
    assert jpy_tx_data["currency"] == "JPY"
    assert jpy_tx_data["fx_rate"] == "0.050000"
    assert jpy_tx_data["base_amount"] == "100.00"

    # Cross-currency Transfer with explicit bank rate (USD 50 -> HKD 388.00)
    cross_tx = client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "transfer",
            "account_id": usd_acc["id"],
            "to_account_id": hkd_acc["id"],
            "amount": "50.00",
            "to_amount": "388.00",
            "occurred_on": today_iso,
            "note": "美元換港幣",
        },
    )
    assert cross_tx.status_code == 201
    cross_data = cross_tx.json()
    assert cross_data["to_amount"] == "388.00"
    assert cross_data["to_currency"] == "HKD"

    # Cross-currency Transfer omitting to_amount resolves automatically (HKD 500 -> JPY 10000)
    auto_cross = client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "transfer",
            "account_id": hkd_acc["id"],
            "to_account_id": jpy_acc["id"],
            "amount": "500.00",
            "occurred_on": today_iso,
            "note": "港幣唱日圓",
        },
    )
    assert auto_cross.status_code == 201
    assert auto_cross.json()["to_amount"] == "10000.00"

    # Reject mismatched to_amount on same-currency Transfer
    bad_same = client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "transfer",
            "account_id": hkd_acc["id"],
            "to_account_id": hkd_acc["id"],
            "amount": "10.00",
            "to_amount": "12.00",
        },
    )
    assert bad_same.status_code == 400

    # Check native balances:
    # HKD: 1000 + 388 - 500 = 888.00
    # JPY: 10000 - 2000 + 10000 = 18000.00 (18000 * 0.05 = 900.00 HKD)
    # USD: 100 - 50 = 50.00 (50 * 7.80 = 390.00 HKD)
    # Total Base Balance = 888 + 900 + 390 = 2178.00 HKD
    accounts = {a["name"]: a for a in client.get("/api/v1/accounts").json()}
    assert accounts["港幣錢包"]["balance"] == "888.00"
    assert accounts["日本旅遊現金"]["balance"] == "18000.00"
    assert accounts["美元儲蓄"]["balance"] == "50.00"

    # Set budget to 500 HKD and check Monthly Overview aggregates strictly in Base Currency HKD
    assert client.put("/api/v1/budget", json={"amount": "500.00"}).status_code == 200
    ov = client.get("/api/v1/overview", params={"month": month_key}).json()
    assert ov["currency"] == "HKD"
    assert ov["total_account_balance"] == "2178.00"
    assert ov["total_expenses"] == "100.00"
    assert ov["budget"]["spent_amount"] == "100.00"
    assert ov["category_breakdown"][0]["total"] == "100.00"

    # Changing JPY rate afterward must NOT mutate the frozen historical transaction base_amount!
    client.put(
        "/api/v1/fx-rates",
        json={
            "from_currency": "JPY",
            "to_currency": "HKD",
            "rate": "0.060000",
            "as_of_date": tomorrow_iso,
        },
    )
    tx_after = client.get(f"/api/v1/transactions/{jpy_tx_data['id']}").json()
    assert tx_after["base_amount"] == "100.00"
    ov_after = client.get("/api/v1/overview", params={"month": month_key}).json()
    assert ov_after["total_expenses"] == "100.00"


def test_pwa_multi_currency_accounts_transactions_and_settings_fx_ui(
    client: TestClient,
) -> None:
    """Exercise PWA /accounts currency creation, /quick-entry cross-transfer, and /settings FX."""
    hkd_html = client.post(
        "/accounts/create",
        data={
            "name": "日常港幣",
            "account_type": "cash",
            "currency": "HKD",
            "initial_balance": "1000.00",
            "is_default": "true",
        },
    )
    assert hkd_html.status_code == 200

    usd_html = client.post(
        "/accounts/create",
        data={
            "name": "外幣美金",
            "account_type": "bank",
            "currency": "USD",
            "initial_balance": "100.00",
        },
    )
    assert usd_html.status_code == 200
    assert "外幣美金" in usd_html.text
    assert "USD" in usd_html.text
    assert "HK$ 778.00" in usd_html.text

    accounts = {a["name"]: a for a in client.get("/api/v1/accounts").json()}
    month_key = date.today().strftime("%Y-%m")

    # Cross-currency transfer via /quick-entry/form-submit
    qe_resp = client.post(
        "/quick-entry/form-submit",
        data={
            "transaction_type": "transfer",
            "account_id": str(accounts["外幣美金"]["id"]),
            "to_account_id": str(accounts["日常港幣"]["id"]),
            "amount": "10.00",
            "to_amount": "77.50",
            "occurred_on": date.today().isoformat(),
            "note": "PWA 跨幣別轉帳",
        },
    )
    assert qe_resp.status_code == 200
    assert qe_resp.headers.get("HX-Refresh") == "true"

    # Direct Account-to-Account cross-currency transfer on /accounts (HKD -> USD)
    assert "帳戶互轉／換匯" in usd_html.text
    direct_transfer = client.post(
        "/accounts/transfer",
        data={
            "account_id": str(accounts["日常港幣"]["id"]),
            "to_account_id": str(accounts["外幣美金"]["id"]),
            "amount": "778.00",
            "occurred_on": date.today().isoformat(),
            "note": "港幣轉美金",
        },
    )
    assert direct_transfer.status_code == 200
    assert "已完成跨幣別轉帳" in direct_transfer.text

    updated_accounts = {a["name"]: a for a in client.get("/api/v1/accounts").json()}
    # 日常港幣: 1000 + 77.50 - 778.00 = 299.50; 外幣美金: 100 - 10 + 100 = 190.00
    assert updated_accounts["日常港幣"]["balance"] == "299.50"
    assert updated_accounts["外幣美金"]["balance"] == "190.00"

    # Settings page must no longer show manual FX rates panel
    settings_page_resp = client.get("/settings")
    assert settings_page_resp.status_code == 200
    assert "多幣別與匯率設定" not in settings_page_resp.text

    # FX Calculator page + auto-refresh API/PWA with fake & failing fetchers
    calc_page = client.get("/fx-calculator")
    assert calc_page.status_code == 200
    assert 'inputmode="decimal"' in calc_page.text
    for code in ("HKD", "USD", "JPY", "CNY", "TWD", "GBP", "EUR", "SGD", "AUD", "CAD", "KRW"):
        assert code in calc_page.text
    assert not EXTERNAL_URL_RE.search(calc_page.text)

    app = cast(FastAPI, client.app)
    app.state.fx_fetcher = _FakeFxFetcher(
        date.today(),
        {"USD": Decimal("7.791000"), "JPY": Decimal("0.052500")},
    )
    api_auto = client.post("/api/v1/fx-rates/auto-refresh?force=true")
    assert api_auto.status_code == 200
    api_auto_json = api_auto.json()
    assert api_auto_json["refreshed"] is True
    assert api_auto_json["changed"] is True
    assert api_auto_json["status"] == "updated"

    # Throttled call without force skips refetch
    api_fresh = client.post("/api/v1/fx-rates/auto-refresh?force=false")
    assert api_fresh.status_code == 200
    assert api_fresh.json()["refreshed"] is False
    assert api_fresh.json()["status"] == "fresh"

    # Live conversion partial: 100 USD -> 779.10 HKD, comma stripping, empty, and invalid input
    conv_usd = client.get(
        "/fx-calculator/convert",
        params={"from_currency": "USD", "amount": "100"},
    )
    assert conv_usd.status_code == 200
    assert "HK$ 779.10" in conv_usd.text

    conv_comma = client.get(
        "/fx-calculator/convert",
        params={"from_currency": "HKD", "amount": "1,000.50"},
    )
    assert conv_comma.status_code == 200
    assert "JPY" in conv_comma.text

    conv_empty = client.get("/fx-calculator/convert", params={"from_currency": "HKD", "amount": ""})
    assert conv_empty.status_code == 200
    assert "USD 0.00" in conv_empty.text

    conv_bad = client.get(
        "/fx-calculator/convert",
        params={"from_currency": "HKD", "amount": "abc"},
    )
    assert conv_bad.status_code == 200
    assert "請輸入有效數字" in conv_bad.text

    # PWA HTMX auto-refresh updates rates & returns OOB status
    app.state.fx_fetcher = _FakeFxFetcher(
        date.today(),
        {"USD": Decimal("7.800000"), "JPY": Decimal("0.053000")},
    )
    pwa_refresh = client.post(
        "/fx-calculator/auto-refresh?force=true",
        data={"amount": "100", "from_currency": "USD"},
    )
    assert pwa_refresh.status_code == 200
    assert "HK$ 780.00" in pwa_refresh.text
    assert 'hx-swap-oob="true"' in pwa_refresh.text

    # Offline fallback returns 200 gracefully without breaking
    app.state.fx_fetcher = _FailingFxFetcher()
    offline_api = client.post("/api/v1/fx-rates/auto-refresh?force=true")
    assert offline_api.status_code == 200
    assert offline_api.json()["status"] == "offline_fallback"

    offline_pwa = client.post(
        "/fx-calculator/auto-refresh?force=true",
        data={"amount": "100", "from_currency": "USD"},
    )
    assert offline_pwa.status_code == 200
    assert "離線快取匯率" in offline_pwa.text
    assert "HK$ 780.00" in offline_pwa.text

    # Record a 餐飲 expense so Overview & Transactions render the croissant Lucide SVG icon
    food_cat_id = next(
        c
        for c in client.get("/api/v1/categories?category_type=expense").json()
        if c["name"] == "餐飲"
    )["id"]
    client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "expense",
            "account_id": updated_accounts["日常港幣"]["id"],
            "category_id": food_cat_id,
            "amount": "45.00",
            "occurred_on": date.today().isoformat(),
            "note": "早餐麵包",
        },
    )

    qe_modal = client.get("/partials/quick-entry-modal")
    assert qe_modal.status_code == 200
    assert "帳戶轉帳" in qe_modal.text
    assert not EXTERNAL_URL_RE.search(qe_modal.text)

    # Lucide settings gear path in header + category icons (croissant / arrow-left-right)
    croissant_marker = "M8.709 2.554"
    settings_gear_marker = "M9.671 4.136"
    transfer_arrow_marker = "M8 3 4 7l4 4"

    for route in ("/", f"/transactions?month={month_key}", "/accounts", "/settings"):
        resp = client.get(route)
        assert resp.status_code == 200
        assert settings_gear_marker in resp.text
        assert not EXTERNAL_URL_RE.search(resp.text)

    overview_html = client.get(f"/?month={month_key}").text
    assert croissant_marker in overview_html
    assert transfer_arrow_marker in overview_html

    tx_html = client.get(f"/transactions?month={month_key}").text
    assert croissant_marker in tx_html
    assert transfer_arrow_marker in tx_html

    settings_html = client.get("/settings").text
    assert croissant_marker in settings_html


def test_category_icon_resolution_defaults_and_keywords() -> None:
    """Verify Lucide icon key resolution across defaults, keywords, and transfers."""
    assert resolve_category_icon_name("餐飲") == "croissant"
    assert resolve_category_icon_name("手搖茶飲") == "coffee"
    assert resolve_category_icon_name("交通") == "train-front"
    assert resolve_category_icon_name("購物") == "shopping-bag"
    assert resolve_category_icon_name("其他") == "tag"
    assert resolve_category_icon_name("未知自訂") == "tag"
    assert resolve_category_icon_name(None, tx_type="transfer") == "arrow-left-right"
