"""Integration tests for optional bi-directional Synced Personal Share (Issue #9)."""

import re
from datetime import date

from fastapi.testclient import TestClient

EXTERNAL_URL_RE = re.compile(r"""(?:src|href)\s*=\s*["']https?://""", re.IGNORECASE)


def _create_account(
    client: TestClient,
    *,
    name: str,
    initial_balance: str,
    account_type: str = "cash",
    is_default: bool = False,
) -> dict[str, object]:
    res = client.post(
        "/api/v1/accounts",
        json={
            "name": name,
            "account_type": account_type,
            "currency": "HKD",
            "initial_balance": initial_balance,
            "is_default": is_default,
        },
    )
    assert res.status_code == 201, res.text
    return dict(res.json())


def _create_group(
    client: TestClient,
    *,
    name: str = "日本旅行",
    friends: list[str] | None = None,
) -> tuple[int, int, dict[str, int]]:
    res = client.post(
        "/api/v1/groups",
        json={"name": name, "member_names": friends or ["Alex"]},
    )
    assert res.status_code == 201, res.text
    grp = res.json()
    self_id = next(int(m["id"]) for m in grp["members"] if m["is_self"])
    member_map = {str(m["name"]): int(m["id"]) for m in grp["members"]}
    return int(grp["id"]), self_id, member_map


def test_sync_rollback_when_no_personal_account_exists(client: TestClient) -> None:
    # Ensure no active personal accounts exist
    for acc in client.get("/api/v1/accounts").json():
        client.patch(f"/api/v1/accounts/{acc['id']}", json={"is_archived": True})

    group_id, self_id, member_map = _create_group(client, name="無帳戶測試")
    alex_id = member_map["Alex"]

    res = client.post(
        f"/api/v1/groups/{group_id}/expenses",
        json={
            "payer_member_id": self_id,
            "description": "拉麵",
            "total_amount": "300.00",
            "split_mode": "equal",
            "splits": [{"member_id": self_id}, {"member_id": alex_id}],
            "sync_personal_share": True,
        },
    )
    assert res.status_code == 400

    # Atomic rollback: no orphan GroupExpense was saved
    detail = client.get(f"/api/v1/groups/{group_id}").json()
    assert detail["expenses"] == []


def test_synced_personal_share_full_api_lifecycle(client: TestClient) -> None:
    cash = _create_account(client, name="現金錢包", initial_balance="1000.00", is_default=True)
    bank = _create_account(
        client,
        name="銀行戶口",
        initial_balance="2000.00",
        account_type="bank",
    )
    cash_id = int(str(cash["id"]))
    bank_id = int(str(bank["id"]))

    categories = client.get("/api/v1/categories", params={"category_type": "expense"}).json()
    other_cat_id = next(int(c["id"]) for c in categories if c["name"] == "其他")
    food_cat_id = next(int(c["id"]) for c in categories if c["name"] == "餐飲")

    group_id, self_id, member_map = _create_group(client)
    alex_id = member_map["Alex"]
    today_iso = date.today().isoformat()
    month_key = today_iso[:7]

    # 1. Create synced Group Expense using default account + default "其他" category
    create_res = client.post(
        f"/api/v1/groups/{group_id}/expenses",
        json={
            "payer_member_id": alex_id,
            "description": "居酒屋晚餐",
            "total_amount": "600.00",
            "split_mode": "equal",
            "occurred_on": today_iso,
            "splits": [{"member_id": self_id}, {"member_id": alex_id}],
            "sync_personal_share": True,
        },
    )
    assert create_res.status_code == 201, create_res.text
    exp = create_res.json()
    exp_id = int(exp["id"])
    tx_id = exp["synced_transaction_id"]
    assert tx_id is not None
    assert exp["synced_account_id"] == cash_id
    assert exp["synced_category_id"] == other_cat_id

    txs = client.get("/api/v1/transactions", params={"month": month_key}).json()
    assert len(txs) == 1
    assert txs[0]["id"] == tx_id
    assert txs[0]["source_group_expense_id"] == exp_id
    assert txs[0]["amount"] == "300.00"
    assert txs[0]["note"] == "[分帳] 居酒屋晚餐"

    balances = {a["id"]: a["balance"] for a in client.get("/api/v1/accounts").json()}
    assert balances[cash_id] == "700.00"
    assert balances[bank_id] == "2000.00"
    assert (
        client.get("/api/v1/overview", params={"month": month_key}).json()["total_expenses"]
        == "300.00"
    )

    # 2. Partial PATCH updates amount, description, and moves personal target account/category
    patch_res = client.patch(
        f"/api/v1/groups/{group_id}/expenses/{exp_id}",
        json={
            "description": "壽司大餐",
            "total_amount": "800.00",
            "personal_account_id": bank_id,
            "personal_category_id": food_cat_id,
        },
    )
    assert patch_res.status_code == 200, patch_res.text
    updated_exp = patch_res.json()
    assert updated_exp["synced_transaction_id"] == tx_id
    assert updated_exp["synced_account_id"] == bank_id
    assert updated_exp["synced_category_id"] == food_cat_id

    txs_after_patch = client.get("/api/v1/transactions", params={"month": month_key}).json()
    assert len(txs_after_patch) == 1
    assert txs_after_patch[0]["amount"] == "400.00"
    assert txs_after_patch[0]["note"] == "[分帳] 壽司大餐"
    assert txs_after_patch[0]["category_id"] == food_cat_id

    balances = {a["id"]: a["balance"] for a in client.get("/api/v1/accounts").json()}
    assert balances[cash_id] == "1000.00"
    assert balances[bank_id] == "1600.00"

    # 3. Toggle sync off -> removes linked personal transaction cleanly
    off_res = client.patch(
        f"/api/v1/groups/{group_id}/expenses/{exp_id}",
        json={"sync_personal_share": False},
    )
    assert off_res.status_code == 200
    assert off_res.json()["synced_transaction_id"] is None
    assert client.get("/api/v1/transactions", params={"month": month_key}).json() == []
    balances = {a["id"]: a["balance"] for a in client.get("/api/v1/accounts").json()}
    assert balances[bank_id] == "2000.00"

    # 4. Re-enable sync on cash account, then edit splits to exclude Self -> clears linked tx
    re_res = client.patch(
        f"/api/v1/groups/{group_id}/expenses/{exp_id}",
        json={"sync_personal_share": True, "personal_account_id": cash_id},
    )
    assert re_res.status_code == 200
    assert re_res.json()["synced_transaction_id"] is not None

    no_self_res = client.patch(
        f"/api/v1/groups/{group_id}/expenses/{exp_id}",
        json={"splits": [{"member_id": alex_id}]},
    )
    assert no_self_res.status_code == 200
    assert no_self_res.json()["synced_transaction_id"] is None
    assert client.get("/api/v1/transactions", params={"month": month_key}).json() == []

    # 5. Include Self again, then delete the Group Expense -> deletes linked transaction
    restore_res = client.patch(
        f"/api/v1/groups/{group_id}/expenses/{exp_id}",
        json={
            "splits": [{"member_id": self_id}, {"member_id": alex_id}],
            "sync_personal_share": True,
        },
    )
    assert restore_res.status_code == 200
    assert restore_res.json()["synced_transaction_id"] is not None

    del_exp_res = client.delete(f"/api/v1/groups/{group_id}/expenses/{exp_id}")
    assert del_exp_res.status_code == 204
    assert client.get("/api/v1/transactions", params={"month": month_key}).json() == []

    # 6. Deleting whole Split Group deletes its synced personal transaction as well
    second_exp = client.post(
        f"/api/v1/groups/{group_id}/expenses",
        json={
            "payer_member_id": self_id,
            "description": "車票",
            "total_amount": "500.00",
            "split_mode": "equal",
            "occurred_on": today_iso,
            "splits": [{"member_id": self_id}, {"member_id": alex_id}],
            "sync_personal_share": True,
            "personal_account_id": cash_id,
        },
    )
    assert second_exp.status_code == 201
    assert len(client.get("/api/v1/transactions", params={"month": month_key}).json()) == 1

    del_grp_res = client.delete(f"/api/v1/groups/{group_id}")
    assert del_grp_res.status_code == 204
    assert client.get("/api/v1/transactions", params={"month": month_key}).json() == []
    balances = {a["id"]: a["balance"] for a in client.get("/api/v1/accounts").json()}
    assert balances[cash_id] == "1000.00"


def test_synced_personal_share_pwa_badges_and_zero_cdn(client: TestClient) -> None:
    cash = _create_account(client, name="隨身現金", initial_balance="1500.00", is_default=True)
    cash_id = int(str(cash["id"]))
    group_id, self_id, member_map = _create_group(client, name="週末露營")
    alex_id = member_map["Alex"]
    today_iso = date.today().isoformat()
    month_key = today_iso[:7]

    # Create synced expense via HTMX PWA endpoint
    create_html = client.post(
        f"/groups/{group_id}/expenses/create",
        data={
            "description": "營地食材",
            "total_amount": "400.00",
            "payer_member_id": str(alex_id),
            "split_mode": "equal",
            "occurred_on": today_iso,
            "participant_ids": [str(self_id), str(alex_id)],
            "sync_personal_share": "true",
            "personal_account_id": str(cash_id),
            "personal_category_id": "",
        },
    )
    assert create_html.status_code == 200
    assert "已同步個人份額" in create_html.text
    assert not EXTERNAL_URL_RE.search(create_html.text)

    # Monthly Overview & Transactions views show "來自分帳" badge
    overview_html = client.get("/", params={"month": month_key})
    assert overview_html.status_code == 200
    assert "來自分帳" in overview_html.text
    assert "[分帳] 營地食材" in overview_html.text
    assert not EXTERNAL_URL_RE.search(overview_html.text)

    tx_html = client.get("/transactions", params={"month": month_key})
    assert tx_html.status_code == 200
    assert "來自分帳" in tx_html.text
    assert "[分帳] 營地食材" in tx_html.text
    assert not EXTERNAL_URL_RE.search(tx_html.text)

    # Uncheck sync via PWA Edit form -> removes synced badge & personal transaction
    expense_id = client.get(f"/api/v1/groups/{group_id}").json()["expenses"][0]["id"]
    edit_html = client.post(
        f"/groups/{group_id}/expenses/{expense_id}/edit",
        data={
            "description": "營地食材",
            "total_amount": "400.00",
            "payer_member_id": str(alex_id),
            "split_mode": "equal",
            "occurred_on": today_iso,
            "participant_ids": [str(self_id), str(alex_id)],
        },
    )
    assert edit_html.status_code == 200
    assert "已同步個人份額" not in edit_html.text
    assert client.get("/api/v1/transactions", params={"month": month_key}).json() == []
