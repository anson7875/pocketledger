"""Integration tests for Monthly Overview, Transactions HTMX PWA, and Pull-to-Refresh."""

import re

from fastapi.testclient import TestClient

EXTERNAL_URL_RE = re.compile(r"""(?:src|href)\s*=\s*["']https?://""", re.IGNORECASE)


def test_overview_immediately_reflects_new_account_and_includes_reload_controls(
    client: TestClient,
) -> None:
    # Create a HK$ 10,000 account and immediately check /
    create_resp = client.post(
        "/accounts/create",
        data={"name": "活期儲蓄", "account_type": "bank", "initial_balance": "10000"},
    )
    assert create_resp.status_code == 200

    overview_resp = client.get("/")
    assert overview_resp.status_code == 200
    html = overview_resp.text
    assert "帳戶總餘額" in html
    assert "HK$ 10,000.00" in html
    assert "/static/js/pull-to-refresh.js" in html
    assert 'aria-label="重新整理"' in html
    assert EXTERNAL_URL_RE.search(html) is None


def test_transactions_pwa_create_filter_edit_delete_lifecycle(client: TestClient) -> None:
    bank = client.post(
        "/api/v1/accounts",
        json={"name": "銀行", "account_type": "bank", "initial_balance": "5000"},
    ).json()
    cats = client.get("/api/v1/categories", params={"category_type": "expense"}).json()
    dining = next(c for c in cats if c["name"] == "餐飲")

    page = client.get("/transactions", params={"month": "2026-12"})
    assert page.status_code == 200
    assert "明細列表" in page.text
    assert "新增交易" not in page.text
    assert EXTERNAL_URL_RE.search(page.text) is None

    # Create expense via center '+' form endpoint, then verify on /transactions & /
    created = client.post(
        "/quick-entry/form-submit",
        data={
            "transaction_type": "expense",
            "account_id": str(bank["id"]),
            "category_id": str(dining["id"]),
            "amount": "180.50",
            "occurred_on": "2026-12-01",
            "note": "港式茶餐廳",
        },
    )
    assert created.status_code == 200
    assert created.headers.get("HX-Refresh") == "true"

    panel = client.get("/transactions/panel", params={"month": "2026-12"})
    assert panel.status_code == 200
    assert "港式茶餐廳" in panel.text
    assert "-HK$ 180.50" in panel.text

    # Overview immediately shows updated total balance and category breakdown
    ov = client.get("/", params={"month": "2026-12"})
    assert ov.status_code == 200
    assert "HK$ 4,819.50" in ov.text
    assert "100.0%" in ov.text

    txs = client.get("/api/v1/transactions", params={"month": "2026-12"}).json()
    tx_id = txs[0]["id"]

    # Edit via HTMX
    edited = client.post(
        f"/transactions/{tx_id}/edit",
        data={
            "transaction_type": "expense",
            "account_id": str(bank["id"]),
            "category_id": str(dining["id"]),
            "amount": "200.00",
            "occurred_on": "2026-12-01",
            "note": "港式茶餐廳加凍飲",
            "filter_month": "2026-12",
        },
    )
    assert edited.status_code == 200
    assert "港式茶餐廳加凍飲" in edited.text
    assert "-HK$ 200.00" in edited.text

    # Filter panel by income hides expense
    filtered = client.get(
        "/transactions/panel",
        params={"month": "2026-12", "transaction_type": "income"},
    )
    assert filtered.status_code == 200
    assert "港式茶餐廳加凍飲" not in filtered.text

    # Delete via HTMX
    deleted = client.post(
        f"/transactions/{tx_id}/delete",
        data={"filter_month": "2026-12"},
    )
    assert deleted.status_code == 200
    assert "港式茶餐廳加凍飲" not in deleted.text
