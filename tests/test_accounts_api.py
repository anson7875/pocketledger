"""Integration tests for /api/v1/accounts, live balances, and archive protection."""

from fastapi.testclient import TestClient


def _seed_sample_transactions(client: TestClient, bank_id: int, card_id: int) -> None:
    expense_cats = client.get("/api/v1/categories", params={"category_type": "expense"}).json()
    income_cats = client.get("/api/v1/categories", params={"category_type": "income"}).json()
    dining_id = next(c["id"] for c in expense_cats if c["name"] == "餐飲")
    salary_id = next(c["id"] for c in income_cats if c["name"] == "薪資")

    # Income +18000.00 to bank
    assert (
        client.post(
            "/api/v1/transactions",
            json={
                "transaction_type": "income",
                "account_id": bank_id,
                "category_id": salary_id,
                "amount": "18000.00",
            },
        ).status_code
        == 201
    )
    # Expense -1200.50 on credit card
    assert (
        client.post(
            "/api/v1/transactions",
            json={
                "transaction_type": "expense",
                "account_id": card_id,
                "category_id": dining_id,
                "amount": "1200.50",
            },
        ).status_code
        == 201
    )
    # Transfer 500.25 from bank to credit card
    assert (
        client.post(
            "/api/v1/transactions",
            json={
                "transaction_type": "transfer",
                "account_id": bank_id,
                "to_account_id": card_id,
                "amount": "500.25",
            },
        ).status_code
        == 201
    )


def test_accounts_crud_and_default_promotion(client: TestClient) -> None:
    # Create all 4 account types
    cash_resp = client.post(
        "/api/v1/accounts",
        json={"name": "現金錢包", "account_type": "cash", "initial_balance": "500"},
    )
    assert cash_resp.status_code == 201
    cash = cash_resp.json()
    assert cash["currency"] == "HKD"
    assert cash["initial_balance"] == "500.00"
    assert cash["balance"] == "500.00"
    assert cash["is_default"] is True  # First active account becomes default automatically

    bank_resp = client.post(
        "/api/v1/accounts",
        json={
            "name": "HSBC 儲蓄",
            "account_type": "bank",
            "initial_balance": "10000.50",
            "is_default": True,
        },
    )
    assert bank_resp.status_code == 201
    bank = bank_resp.json()
    assert bank["is_default"] is True

    # Previous default should be cleared
    cash_after = client.get(f"/api/v1/accounts/{cash['id']}").json()
    assert cash_after["is_default"] is False

    ewallet_resp = client.post(
        "/api/v1/accounts",
        json={"name": "八達通", "account_type": "e_wallet", "initial_balance": "120"},
    )
    assert ewallet_resp.status_code == 201

    card_resp = client.post(
        "/api/v1/accounts",
        json={"name": "Visa 信用卡", "account_type": "credit_card", "initial_balance": "0"},
    )
    assert card_resp.status_code == 201

    # Duplicate name returns 409
    dup_resp = client.post(
        "/api/v1/accounts",
        json={"name": "現金錢包", "account_type": "cash", "initial_balance": "0"},
    )
    assert dup_resp.status_code == 409

    # Reject float payload
    float_resp = client.post(
        "/api/v1/accounts",
        json={"name": "浮點錯誤", "account_type": "cash", "initial_balance": 12.34},
    )
    assert float_resp.status_code == 422

    # Archive current default -> promotes another active account
    archive_resp = client.post(f"/api/v1/accounts/{bank['id']}/archive")
    assert archive_resp.status_code == 200
    assert archive_resp.json()["is_archived"] is True
    assert archive_resp.json()["is_default"] is False

    # Cannot set archived account as default
    bad_default = client.patch(f"/api/v1/accounts/{bank['id']}", json={"is_default": True})
    assert bad_default.status_code == 400

    active_list = client.get("/api/v1/accounts").json()
    assert len(active_list) == 3
    assert any(item["is_default"] is True for item in active_list)

    # Unarchive and delete unused account
    unarchive_resp = client.post(f"/api/v1/accounts/{bank['id']}/unarchive")
    assert unarchive_resp.status_code == 200
    assert unarchive_resp.json()["is_archived"] is False

    del_resp = client.delete(f"/api/v1/accounts/{ewallet_resp.json()['id']}")
    assert del_resp.status_code == 204


def test_account_live_balance_and_archive_protection(client: TestClient) -> None:
    bank = client.post(
        "/api/v1/accounts",
        json={"name": "銀行戶口", "account_type": "bank", "initial_balance": "1000.00"},
    ).json()
    card = client.post(
        "/api/v1/accounts",
        json={"name": "信用卡", "account_type": "credit_card", "initial_balance": "0.00"},
    ).json()

    _seed_sample_transactions(client, bank_id=bank["id"], card_id=card["id"])

    # Bank: 1000.00 + 18000.00 - 500.25 = 18499.75
    bank_live = client.get(f"/api/v1/accounts/{bank['id']}").json()
    assert bank_live["balance"] == "18499.75"

    # Card: 0.00 + 500.25 - 1200.50 = -700.25
    card_live = client.get(f"/api/v1/accounts/{card['id']}").json()
    assert card_live["balance"] == "-700.25"

    # Hard delete must be rejected with 409 Conflict; archiving succeeds
    del_resp = client.delete(f"/api/v1/accounts/{card['id']}")
    assert del_resp.status_code == 409

    archive_resp = client.post(f"/api/v1/accounts/{card['id']}/archive")
    assert archive_resp.status_code == 200
    assert archive_resp.json()["is_archived"] is True
