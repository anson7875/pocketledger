"""Integration tests for Quick Entry API endpoints and HTMX bottom-sheet modal."""

import re

from fastapi.testclient import TestClient

EXTERNAL_URL_RE = re.compile(r"""(?:src|href)\s*=\s*["']https?://""", re.IGNORECASE)


def test_quick_parse_and_quick_create_api(client: TestClient) -> None:
    # Fails clearly before any Account exists
    no_acct = client.post("/api/v1/transactions/quick-parse", json={"text": "晚餐 120 #餐飲"})
    assert no_acct.status_code == 400
    assert "帳戶" in no_acct.json()["detail"]

    cash = client.post(
        "/api/v1/accounts",
        json={"name": "現金", "account_type": "cash", "initial_balance": "1000"},
    ).json()
    bank = client.post(
        "/api/v1/accounts",
        json={"name": "銀行", "account_type": "bank", "initial_balance": "5000"},
    ).json()

    # Parse preview omitting @Account and #Category -> resolves default account & 其他
    preview_default = client.post(
        "/api/v1/transactions/quick-parse",
        json={"text": "便利店 35"},
    )
    assert preview_default.status_code == 200
    p_def = preview_default.json()
    assert p_def["transaction_type"] == "expense"
    assert p_def["amount"] == "35.00"
    assert p_def["category_name"] == "其他"
    assert p_def["category_will_be_created"] is False
    assert p_def["account_name"] == "現金"

    # Parse preview with unknown #咖啡廳 does NOT mutate categories table
    preview_new = client.post(
        "/api/v1/transactions/quick-parse",
        json={"text": "手沖咖啡 68 #咖啡廳 @銀行"},
    )
    assert preview_new.status_code == 200
    assert preview_new.json()["category_will_be_created"] is True
    assert preview_new.json()["category_id"] is None
    assert preview_new.json()["account_id"] == bank["id"]

    cats_before = client.get("/api/v1/categories", params={"category_type": "expense"}).json()
    assert all(c["name"] != "咖啡廳" for c in cats_before)

    # Unknown @Account fails
    bad_acct = client.post(
        "/api/v1/transactions/quick-parse",
        json={"text": "晚餐 120 @不存在"},
    )
    assert bad_acct.status_code == 400

    # Quick create auto-creates #咖啡廳 (expense) and deducts bank balance
    created_exp = client.post(
        "/api/v1/transactions/quick",
        json={"text": "手沖咖啡 68 #咖啡廳 @銀行", "occurred_on": "2026-12-01"},
    )
    assert created_exp.status_code == 201
    exp_data = created_exp.json()
    assert exp_data["category_name"] == "咖啡廳"
    assert exp_data["account_name"] == "銀行"
    assert exp_data["amount"] == "68.00"
    assert client.get(f"/api/v1/accounts/{bank['id']}").json()["balance"] == "4932.00"

    # Quick create Income with unknown #股息 auto-creates income category
    created_inc = client.post(
        "/api/v1/transactions/quick",
        json={"text": "+派息 1200 #股息", "occurred_on": "2026-12-01"},
    )
    assert created_inc.status_code == 201
    inc_data = created_inc.json()
    assert inc_data["transaction_type"] == "income"
    assert inc_data["category_name"] == "股息"
    assert inc_data["account_id"] == cash["id"]
    assert client.get(f"/api/v1/accounts/{cash['id']}").json()["balance"] == "2200.00"


def test_quick_entry_modal_and_htmx_flows(client: TestClient) -> None:
    cash = client.post(
        "/api/v1/accounts",
        json={"name": "現金", "account_type": "cash", "initial_balance": "1000"},
    ).json()
    bank = client.post(
        "/api/v1/accounts",
        json={"name": "銀行", "account_type": "bank", "initial_balance": "5000"},
    ).json()

    modal = client.get("/partials/quick-entry-modal")
    assert modal.status_code == 200
    assert "快捷輸入" in modal.text
    assert "表單輸入" in modal.text
    assert "轉帳" in modal.text
    assert EXTERNAL_URL_RE.search(modal.text) is None

    # Empty preview shows syntax hint
    empty_prev = client.post("/partials/quick-entry-preview", data={"text": ""})
    assert empty_prev.status_code == 200
    assert "晚餐 240 #餐飲 @現金" in empty_prev.text

    # Live preview shows pills + auto-create indicator
    live_prev = client.post(
        "/partials/quick-entry-preview",
        data={"text": "珍珠奶茶 38 #手搖飲"},
    )
    assert live_prev.status_code == 200
    assert "HK$ 38.00" in live_prev.text
    assert "#手搖飲" in live_prev.text
    assert "將自動建立" in live_prev.text
    assert "@現金" in live_prev.text

    # Invalid input shows inline error in preview
    err_prev = client.post("/partials/quick-entry-preview", data={"text": "珍珠奶茶"})
    assert err_prev.status_code == 200
    assert "找不到有效金額" in err_prev.text

    # Invalid submit returns inline alert without HX-Refresh
    bad_submit = client.post("/quick-entry/submit", data={"text": "珍珠奶茶"})
    assert bad_submit.status_code == 200
    assert "HX-Refresh" not in bad_submit.headers
    assert "找不到有效金額" in bad_submit.text

    # Valid shorthand submit creates tx and triggers HX-Refresh
    ok_submit = client.post(
        "/quick-entry/submit",
        data={"text": "珍珠奶茶 38 #手搖飲", "occurred_on": "2026-12-01"},
    )
    assert ok_submit.status_code == 200
    assert ok_submit.headers.get("HX-Refresh") == "true"
    assert client.get(f"/api/v1/accounts/{cash['id']}").json()["balance"] == "962.00"

    # Structured form submit supports Transfer
    xfer_submit = client.post(
        "/quick-entry/form-submit",
        data={
            "transaction_type": "transfer",
            "account_id": str(bank["id"]),
            "to_account_id": str(cash["id"]),
            "amount": "500",
            "occurred_on": "2026-12-01",
            "note": "提款",
        },
    )
    assert xfer_submit.status_code == 200
    assert xfer_submit.headers.get("HX-Refresh") == "true"
    assert client.get(f"/api/v1/accounts/{bank['id']}").json()["balance"] == "4500.00"
    assert client.get(f"/api/v1/accounts/{cash['id']}").json()["balance"] == "1462.00"
