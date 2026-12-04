"""End-to-end verification for PocketLedger Phase 3 Multi-Currency & Analytics."""

import csv
import io
import json
import re
from datetime import date, timedelta
from decimal import Decimal

from fastapi.testclient import TestClient

EXTERNAL_URL_RE = re.compile(r"""https?://""", re.IGNORECASE)


def _create_account(
    client: TestClient,
    *,
    name: str,
    account_type: str,
    currency: str,
    initial_balance: str,
    is_default: bool = False,
) -> int:
    resp = client.post(
        "/api/v1/accounts",
        json={
            "name": name,
            "account_type": account_type,
            "currency": currency,
            "initial_balance": initial_balance,
            "is_default": is_default,
        },
    )
    assert resp.status_code == 201, resp.text
    return int(resp.json()["id"])


def test_phase3_e2e_multi_currency_analytics_backup_and_zero_cdn(
    client: TestClient,
) -> None:
    """Verify full Phase 3 workflow across FX, Transfers, Analytics, Backup, and Zero-CDN PWA."""
    today = date.today()
    month_key = today.strftime("%Y-%m")
    prev_month_end = today.replace(day=1) - timedelta(days=1)
    prev_month_day = prev_month_end.replace(day=10)
    target_year = today.year

    # 1. Seed dated FX rate snapshots for previous month and today
    for from_cur, prev_rate, curr_rate in (
        ("USD", "7.750000", "7.800000"),
        ("JPY", "0.051000", "0.052000"),
    ):
        r_prev = client.put(
            "/api/v1/fx-rates",
            json={
                "from_currency": from_cur,
                "to_currency": "HKD",
                "rate": prev_rate,
                "as_of_date": prev_month_day.isoformat(),
            },
        )
        assert r_prev.status_code == 200, r_prev.text
        r_curr = client.put(
            "/api/v1/fx-rates",
            json={
                "from_currency": from_cur,
                "to_currency": "HKD",
                "rate": curr_rate,
                "as_of_date": today.isoformat(),
            },
        )
        assert r_curr.status_code == 200, r_curr.text

    # 2. Create multi-currency Accounts and configure Monthly Budget
    hkd_cash_id = _create_account(
        client,
        name="港幣現金",
        account_type="cash",
        currency="HKD",
        initial_balance="5000.00",
        is_default=True,
    )
    usd_bank_id = _create_account(
        client,
        name="美元戶口",
        account_type="bank",
        currency="USD",
        initial_balance="200.00",
    )
    jpy_wallet_id = _create_account(
        client,
        name="日圓錢包",
        account_type="e_wallet",
        currency="JPY",
        initial_balance="10000.00",
    )
    card_id = _create_account(
        client,
        name="港幣信用卡",
        account_type="credit_card",
        currency="HKD",
        initial_balance="0.00",
    )

    budget_resp = client.put("/api/v1/budget", json={"amount": "2000.00"})
    assert budget_resp.status_code == 200, budget_resp.text

    categories = client.get("/api/v1/categories").json()
    food_id = next(c["id"] for c in categories if c["name"] == "餐飲")
    shopping_id = next(c["id"] for c in categories if c["name"] == "購物")

    # 3. Record cross-currency transfer (via PWA form) + multi-currency expenses
    pwa_transfer = client.post(
        "/accounts/transfer",
        data={
            "account_id": str(hkd_cash_id),
            "to_account_id": str(usd_bank_id),
            "amount": "780.00",
            "to_amount": "100.00",
            "occurred_on": today.isoformat(),
            "note": "港幣換美元",
        },
    )
    assert pwa_transfer.status_code == 200
    assert "帳戶互轉" in pwa_transfer.text or "轉帳" in pwa_transfer.text

    # JPY expense: 2000 JPY @ 0.052 = 104.00 HKD
    jpy_exp = client.post(
        "/api/v1/transactions",
        json={
            "account_id": jpy_wallet_id,
            "category_id": food_id,
            "transaction_type": "expense",
            "amount": "2000.00",
            "occurred_on": today.isoformat(),
            "note": "東京拉麵",
        },
    )
    assert jpy_exp.status_code == 201, jpy_exp.text
    assert jpy_exp.json()["fx_rate"] == "0.052000"
    assert jpy_exp.json()["base_amount"] == "104.00"

    # USD expense: 20 USD @ 7.80 = 156.00 HKD
    usd_exp = client.post(
        "/api/v1/transactions",
        json={
            "account_id": usd_bank_id,
            "category_id": shopping_id,
            "transaction_type": "expense",
            "amount": "20.00",
            "occurred_on": today.isoformat(),
            "note": "雲端工具訂閱",
        },
    )
    assert usd_exp.status_code == 201, usd_exp.text
    assert usd_exp.json()["fx_rate"] == "7.800000"
    assert usd_exp.json()["base_amount"] == "156.00"

    # Credit Card HKD expense: 400.00 HKD (creates Liability)
    card_exp = client.post(
        "/api/v1/transactions",
        json={
            "account_id": card_id,
            "category_id": food_id,
            "transaction_type": "expense",
            "amount": "400.00",
            "occurred_on": today.isoformat(),
            "note": "朋友晚飯",
        },
    )
    assert card_exp.status_code == 201, card_exp.text

    # Expected current month expenses = 104 + 156 + 400 = 660.00 HKD (transfer excluded)
    overview_before = client.get("/api/v1/overview", params={"month": month_key}).json()
    assert overview_before["total_expenses"] == "660.00"
    assert overview_before["budget"]["spent_amount"] == "660.00"

    # 4. Update today's USD rate to 7.85 -> historical Overview stays frozen, Net Worth updates
    rate_bump = client.put(
        "/api/v1/fx-rates",
        json={
            "from_currency": "USD",
            "to_currency": "HKD",
            "rate": "7.850000",
            "as_of_date": today.isoformat(),
        },
    )
    assert rate_bump.status_code == 200

    overview_after = client.get("/api/v1/overview", params={"month": month_key}).json()
    assert overview_after["total_expenses"] == "660.00"
    assert overview_after["budget"]["spent_amount"] == "660.00"
    # Balances: HKD cash=4220, USD bank=280*7.85=2198, JPY wallet=8000*0.052=416, Card=-400
    # Net = 4220 + 2198 + 416 - 400 = 6434.00
    assert overview_after["total_account_balance"] == "6434.00"

    # 5. Analytics overview (6 & 12 months), Annual Summary & CSV/JSON Exports
    analytics_6 = client.get("/api/v1/analytics/overview", params={"months": 6}).json()
    nw = analytics_6["net_worth"]
    assert nw["current_assets"] == "6834.00"
    assert nw["current_liabilities"] == "400.00"
    assert nw["current_net_worth"] == "6434.00"
    holdings = {h["currency"]: h for h in nw["currency_breakdown"]}
    assert set(holdings.keys()) == {"HKD", "USD", "JPY"}
    assert holdings["USD"]["native_balance"] == "280.00"
    assert holdings["USD"]["base_balance"] == "2198.00"
    assert holdings["JPY"]["native_balance"] == "8000.00"
    assert holdings["JPY"]["base_balance"] == "416.00"

    comp_this_month = next(
        pt for pt in analytics_6["monthly_comparison"]["points"] if pt["month"] == month_key
    )
    assert comp_this_month["expenses"] == "660.00"

    analytics_12 = client.get("/api/v1/analytics/overview", params={"months": 12}).json()
    assert len(analytics_12["net_worth"]["points"]) == 12

    annual = client.get("/api/v1/analytics/annual", params={"year": target_year}).json()
    assert annual["total_expenses"] == "660.00"
    assert annual["category_breakdown"][0]["category_name"] == "餐飲"

    csv_resp = client.get("/api/v1/analytics/export", params={"year": target_year, "format": "csv"})
    assert csv_resp.status_code == 200
    assert csv_resp.content.startswith(b"\xef\xbb\xbf")
    csv_rows = list(csv.reader(io.StringIO(csv_resp.content.decode("utf-8-sig"))))
    assert ["全年總支出", "660.00"] in csv_rows

    json_resp = client.get(
        "/api/v1/analytics/export", params={"year": target_year, "format": "json"}
    )
    assert json_resp.status_code == 200
    exported_json = json.loads(json_resp.content.decode("utf-8"))
    assert Decimal(exported_json["total_expenses"]) == Decimal("660.00")

    # 6. Full Backup & Atomic Restore preserves FX rates, frozen tx fields, and Net Worth
    backup_payload = client.get("/api/v1/backup/export").json()
    assert client.post("/api/v1/demo/clear", json={"confirm": True}).status_code == 200
    restore_resp = client.post(
        "/api/v1/backup/restore",
        json={"confirm": True, "backup": backup_payload},
    )
    assert restore_resp.status_code == 200, restore_resp.text

    restored_analytics = client.get("/api/v1/analytics/overview", params={"months": 6}).json()
    assert restored_analytics["net_worth"]["current_net_worth"] == "6434.00"
    restored_overview = client.get("/api/v1/overview", params={"month": month_key}).json()
    assert restored_overview["total_expenses"] == "660.00"

    # 7. Full Zero-CDN PWA offline sweep across all routes
    for route in (
        f"/?month={month_key}",
        f"/transactions?month={month_key}",
        "/groups",
        "/accounts",
        "/settings",
        "/analytics",
        f"/analytics/panel?months=12&year={target_year}",
        "/receipts/scan",
        "/partials/quick-entry-modal",
    ):
        resp = client.get(route)
        assert resp.status_code == 200, f"Route failed: {route}"
        assert not EXTERNAL_URL_RE.search(resp.text), f"External URL found in {route}"
