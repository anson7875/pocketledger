"""Integration tests for Phase 1 polish: synced-tx group link, factory reset, and JSON backup."""

import json
import re
from datetime import date

import pytest
from fastapi.testclient import TestClient

from pocketledger.cli import main as cli_main
from pocketledger.db.session import create_db_engine, create_session_factory
from pocketledger.services import accounts as account_service
from pocketledger.services import categories as category_service

EXTERNAL_URL_RE = re.compile(r"""https?://""", re.IGNORECASE)


def test_synced_transaction_protected_and_links_back_to_group(client: TestClient) -> None:
    reset_res = client.post("/api/v1/demo/reset", json={"confirm": True})
    assert reset_res.status_code == 200

    month_key = date.today().strftime("%Y-%m")
    txs = client.get("/api/v1/transactions", params={"month": month_key}).json()
    synced_tx = next(t for t in txs if t["source_group_expense_id"] is not None)
    normal_tx = next(t for t in txs if t["source_group_expense_id"] is None)
    group_id = synced_tx["source_group_id"]
    assert group_id is not None

    # API GET works, while direct PATCH/DELETE on synced tx is rejected cleanly
    assert client.get(f"/api/v1/transactions/{synced_tx['id']}").status_code == 200
    patch_res = client.patch(
        f"/api/v1/transactions/{synced_tx['id']}",
        json={"note": "擅自修改"},
    )
    assert patch_res.status_code == 400
    del_res = client.delete(f"/api/v1/transactions/{synced_tx['id']}")
    assert del_res.status_code == 400

    # Overview & Transactions PWA link back directly to /groups/{group_id}
    overview_html = client.get("/", params={"month": month_key})
    assert overview_html.status_code == 200
    assert f'/groups/{group_id}"' in overview_html.text
    assert "來自分帳 →" in overview_html.text
    assert not EXTERNAL_URL_RE.search(overview_html.text)

    tx_html = client.get("/transactions", params={"month": month_key})
    assert tx_html.status_code == 200
    assert f'/groups/{group_id}"' in tx_html.text
    assert "前往分帳編輯／刪除 →" in tx_html.text
    assert f"/transactions/{synced_tx['id']}/delete" not in tx_html.text
    assert f"/transactions/{normal_tx['id']}/delete" in tx_html.text
    assert not EXTERNAL_URL_RE.search(tx_html.text)


def test_factory_reset_clear_all_across_api_cli_and_pwa(
    client: TestClient,
    test_db_url: str,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    # Seed demo data first
    assert client.post("/api/v1/demo/reset", json={"confirm": True}).status_code == 200
    assert len(client.get("/api/v1/accounts").json()) == 4

    # API requires confirm=true
    assert client.post("/api/v1/demo/clear", json={"confirm": False}).status_code == 400
    assert len(client.get("/api/v1/accounts").json()) == 4

    # Confirmed API clear empties accounts/txs/groups while keeping default categories
    clear_api = client.post("/api/v1/demo/clear", json={"confirm": True})
    assert clear_api.status_code == 200
    assert clear_api.json()["categories_seeded"] >= 10
    assert client.get("/api/v1/accounts").json() == []
    assert client.get("/api/v1/transactions").json() == []
    assert client.get("/api/v1/groups").json() == []
    assert len(client.get("/api/v1/categories").json()) >= 10

    # PWA clear requires confirmation checkbox, then clears on confirmed POST
    assert client.post("/api/v1/demo/reset", json={"confirm": True}).status_code == 200
    unconfirmed_pwa = client.post("/settings/demo/clear", data={})
    assert unconfirmed_pwa.status_code == 200
    assert "請先勾選確認框" in unconfirmed_pwa.text
    assert len(client.get("/api/v1/accounts").json()) == 4

    confirmed_pwa = client.post("/settings/demo/clear", data={"confirm_clear": "true"})
    assert confirmed_pwa.status_code == 200
    assert "已清空所有帳本資料並恢復初始預設" in confirmed_pwa.text
    assert client.get("/api/v1/accounts").json() == []

    # CLI clear-all with prompt cancel vs --yes
    assert cli_main(["demo-reset", "--yes", "--database-url", test_db_url]) == 0
    monkeypatch.setattr("builtins.input", lambda _prompt: "n")
    assert cli_main(["clear-all", "--database-url", test_db_url]) == 0
    assert "已取消" in capsys.readouterr().out

    engine = create_db_engine(test_db_url)
    session_factory = create_session_factory(engine)
    try:
        with session_factory() as db:
            assert len(account_service.list_accounts(db)) == 4
    finally:
        engine.dispose()

    assert cli_main(["clear-all", "--yes", "--database-url", test_db_url]) == 0
    assert "恢復初始預設" in capsys.readouterr().out
    engine = create_db_engine(test_db_url)
    session_factory = create_session_factory(engine)
    try:
        with session_factory() as db:
            assert account_service.list_accounts(db) == []
            assert len(category_service.list_categories(db)) >= 10
    finally:
        engine.dispose()


def test_backup_export_and_atomic_restore_api_and_pwa(client: TestClient) -> None:
    assert client.post("/api/v1/demo/reset", json={"confirm": True}).status_code == 200
    month_key = date.today().strftime("%Y-%m")

    # Export JSON backup
    export_res = client.get("/api/v1/backup/export")
    assert export_res.status_code == 200
    assert "attachment;" in export_res.headers.get("content-disposition", "")
    backup_payload = export_res.json()
    assert backup_payload["schema_version"] == 1
    assert len(backup_payload["accounts"]) == 4
    assert len(backup_payload["transactions"]) == 9

    # Clear everything, verify empty, then restore via API
    assert client.post("/api/v1/demo/clear", json={"confirm": True}).status_code == 200
    assert client.get("/api/v1/accounts").json() == []

    # Unconfirmed or float-corrupted payload must fail without wiping custom data
    client.post(
        "/api/v1/accounts",
        json={"name": "保護中帳戶", "account_type": "cash", "initial_balance": "77.00"},
    )
    assert (
        client.post(
            "/api/v1/backup/restore",
            json={"confirm": False, "backup": backup_payload},
        ).status_code
        == 400
    )

    bad_payload = json.loads(json.dumps(backup_payload))
    bad_payload["accounts"][0]["initial_balance"] = 123.45
    assert (
        client.post(
            "/api/v1/backup/restore",
            json={"confirm": True, "backup": bad_payload},
        ).status_code
        == 400
    )
    assert [a["name"] for a in client.get("/api/v1/accounts").json()] == ["保護中帳戶"]

    # Valid API restore recovers full state cleanly
    restore_api = client.post(
        "/api/v1/backup/restore",
        json={"confirm": True, "backup": backup_payload},
    )
    assert restore_api.status_code == 200, restore_api.text
    assert restore_api.json()["accounts_restored"] == 4
    assert restore_api.json()["transactions_restored"] == 9
    assert client.get("/api/v1/overview", params={"month": month_key}).json()["total_expenses"] == (
        "1327.50"
    )

    # Clear again and test PWA multipart upload restore + bad JSON guard
    assert client.post("/api/v1/demo/clear", json={"confirm": True}).status_code == 200
    bad_upload = client.post(
        "/settings/backup/restore",
        data={"confirm_restore": "true"},
        files={"backup_file": ("broken.json", b"{not valid json", "application/json")},
    )
    assert bad_upload.status_code == 200
    assert "有效的 UTF-8 JSON" in bad_upload.text

    good_bytes = json.dumps(backup_payload, ensure_ascii=False).encode("utf-8")
    good_upload = client.post(
        "/settings/backup/restore",
        data={"confirm_restore": "true"},
        files={"backup_file": ("pocketledger-backup.json", good_bytes, "application/json")},
    )
    assert good_upload.status_code == 200
    assert "已成功從備份檔還原" in good_upload.text
    assert "現金錢包" in client.get("/accounts").text
    assert not EXTERNAL_URL_RE.search(good_upload.text)
