"""Integration tests for synthetic Demo dataset reset and Phase 1 offline verification."""

import re
from datetime import date

import pytest
from fastapi.testclient import TestClient

from pocketledger.cli import main as cli_main
from pocketledger.config import Settings
from pocketledger.db.session import create_db_engine, create_session_factory
from pocketledger.services import accounts as account_service
from pocketledger.services import groups as group_service

EXTERNAL_URL_RE = re.compile(r"""https?://""", re.IGNORECASE)
CSS_EXTERNAL_REQ_RE = re.compile(r"""(?:url\(|@import\s+)['"]?https?://""", re.IGNORECASE)


def test_demo_reset_api_confirmation_balances_and_idempotency(client: TestClient) -> None:
    # Seed an existing custom account first
    existing = client.post(
        "/api/v1/accounts",
        json={
            "name": "舊有帳戶",
            "account_type": "cash",
            "currency": "HKD",
            "initial_balance": "500.00",
        },
    )
    assert existing.status_code == 201

    # Reject unconfirmed reset without touching existing data
    unconfirmed = client.post("/api/v1/demo/reset", json={"confirm": False})
    assert unconfirmed.status_code == 400
    assert [a["name"] for a in client.get("/api/v1/accounts").json()] == ["舊有帳戶"]

    # Execute confirmed reset
    first_reset = client.post("/api/v1/demo/reset", json={"confirm": True})
    assert first_reset.status_code == 200, first_reset.text
    summary = first_reset.json()
    assert summary["accounts_created"] == 4
    assert summary["transactions_created"] == 9
    assert summary["groups_created"] == 1
    assert summary["group_expenses_created"] == 3
    assert summary["settlements_created"] == 1
    assert summary["currency"] == "HKD"

    accounts = client.get("/api/v1/accounts").json()
    by_name = {a["name"]: a for a in accounts}
    assert set(by_name.keys()) == {"現金錢包", "恆生銀行", "PayMe 電子錢包", "滙豐信用卡"}
    assert by_name["現金錢包"]["account_type"] == "cash"
    assert by_name["現金錢包"]["balance"] == "1018.00"
    assert by_name["恆生銀行"]["account_type"] == "bank"
    assert by_name["恆生銀行"]["balance"] == "54274.50"
    assert by_name["PayMe 電子錢包"]["account_type"] == "e_wallet"
    assert by_name["PayMe 電子錢包"]["balance"] == "1180.00"
    assert by_name["滙豐信用卡"]["account_type"] == "credit_card"
    assert by_name["滙豐信用卡"]["balance"] == "0.00"

    month_key = date.today().strftime("%Y-%m")
    overview = client.get("/api/v1/overview", params={"month": month_key}).json()
    assert overview["total_income"] == "26500.00"
    assert overview["total_expenses"] == "1327.50"
    assert overview["net_cash_flow"] == "25172.50"

    groups = client.get("/api/v1/groups").json()
    assert len(groups) == 1
    group_detail = client.get(f"/api/v1/groups/{groups[0]['id']}").json()
    synced = [exp for exp in group_detail["expenses"] if exp["synced_transaction_id"] is not None]
    assert len(synced) == 2

    settlements = client.get(f"/api/v1/groups/{groups[0]['id']}/settlements").json()
    assert len(settlements["records"]) == 1

    # Add extra custom data and run reset a second time -> strictly idempotent
    extra = client.post(
        "/api/v1/accounts",
        json={"name": "臨時帳戶", "account_type": "cash", "initial_balance": "999.00"},
    )
    assert extra.status_code == 201
    second_reset = client.post("/api/v1/demo/reset", json={"confirm": True})
    assert second_reset.status_code == 200
    assert second_reset.json()["accounts_created"] == 4
    accounts_after = client.get("/api/v1/accounts").json()
    assert {a["name"] for a in accounts_after} == {
        "現金錢包",
        "恆生銀行",
        "PayMe 電子錢包",
        "滙豐信用卡",
    }


def test_cli_demo_reset_respects_prompt_and_populates_db(
    test_db_url: str,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    # Declining interactive prompt keeps DB untouched
    monkeypatch.setattr("builtins.input", lambda _prompt: "n")
    code_cancel = cli_main(["demo-reset", "--database-url", test_db_url])
    assert code_cancel == 0
    assert "已取消" in capsys.readouterr().out

    engine = create_db_engine(test_db_url)
    session_factory = create_session_factory(engine)
    try:
        with session_factory() as db:
            assert account_service.list_accounts(db) == []
    finally:
        engine.dispose()

    # Running with --yes migrates and loads full demo dataset cleanly
    code_ok = cli_main(["demo-reset", "--yes", "--database-url", test_db_url])
    assert code_ok == 0
    assert "Demo 假資料" in capsys.readouterr().out

    engine = create_db_engine(test_db_url)
    session_factory = create_session_factory(engine)
    try:
        with session_factory() as db:
            accounts = account_service.list_accounts(db)
            groups = group_service.list_groups(db)
            assert len(accounts) == 4
            assert len(groups) == 1
    finally:
        engine.dispose()


def test_pwa_demo_reset_guard_and_full_offline_zero_cdn_verification(
    client: TestClient,
) -> None:
    settings = Settings()
    assert settings.default_currency == "HKD"

    # Pre-existing account must survive an unconfirmed POST
    client.post(
        "/api/v1/accounts",
        json={"name": "保留帳戶", "account_type": "cash", "initial_balance": "100.00"},
    )
    unconfirmed = client.post("/settings/demo/reset", data={})
    assert unconfirmed.status_code == 200
    assert "請先勾選確認框" in unconfirmed.text
    assert "保留帳戶" in client.get("/accounts").text

    # Confirmed POST replaces data and returns populated settings panel
    confirmed = client.post("/settings/demo/reset", data={"confirm_reset": "true"})
    assert confirmed.status_code == 200
    assert "已成功載入香港繁中 Demo 假資料" in confirmed.text
    accounts_html = client.get("/accounts").text
    assert "現金錢包" in accounts_html
    assert "恆生銀行" in accounts_html
    assert "保留帳戶" not in accounts_html

    group_id = client.get("/api/v1/groups").json()[0]["id"]
    month_key = date.today().strftime("%Y-%m")

    # Phase 1 offline verification: every HTML route & local asset serves 200 with zero CDN URLs
    html_routes = [
        f"/?month={month_key}",
        f"/transactions?month={month_key}",
        "/groups",
        f"/groups/{group_id}",
        "/accounts",
        "/settings",
        "/analytics",
        "/receipts/scan",
        "/fx-calculator",
        "/partials/quick-entry-modal",
    ]
    for route in html_routes:
        resp = client.get(route)
        assert resp.status_code == 200, f"Route failed: {route}"
        assert not EXTERNAL_URL_RE.search(resp.text), f"External URL found in {route}"

    static_assets = [
        "/manifest.json",
        "/static/css/app.css",
        "/static/js/htmx.min.js",
        "/static/js/pull-to-refresh.js",
        "/static/icons/icon.svg",
    ]
    for asset in static_assets:
        resp = client.get(asset)
        assert resp.status_code == 200, f"Static asset failed: {asset}"
        assert len(resp.content) > 0
        if asset == "/static/css/app.css":
            assert not CSS_EXTERNAL_REQ_RE.search(resp.text)
        elif asset == "/manifest.json":
            assert not EXTERNAL_URL_RE.search(resp.text)
