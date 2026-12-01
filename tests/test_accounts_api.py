"""Integration tests for /api/v1/accounts, live balances, and archive protection."""

from fastapi.testclient import TestClient
from sqlalchemy import create_engine, text


def _seed_transactions_table(test_db_url: str, bank_id: int, card_id: int) -> None:
    engine = create_engine(test_db_url)
    try:
        with engine.begin() as conn:
            conn.execute(
                text(
                    """
                    CREATE TABLE transactions (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        transaction_type VARCHAR(20) NOT NULL,
                        account_id INTEGER NOT NULL,
                        to_account_id INTEGER NULL,
                        category_id INTEGER NULL,
                        amount VARCHAR(32) NOT NULL
                    )
                    """
                )
            )
            # Income +18000.00 to bank
            conn.execute(
                text(
                    "INSERT INTO transactions "
                    "(transaction_type, account_id, to_account_id, amount) "
                    "VALUES ('income', :bank_id, NULL, '18000.00')"
                ),
                {"bank_id": bank_id},
            )
            # Expense -1200.50 on credit card
            conn.execute(
                text(
                    "INSERT INTO transactions "
                    "(transaction_type, account_id, to_account_id, amount) "
                    "VALUES ('expense', :card_id, NULL, '1200.50')"
                ),
                {"card_id": card_id},
            )
            # Transfer 500.25 from bank to credit card
            conn.execute(
                text(
                    "INSERT INTO transactions "
                    "(transaction_type, account_id, to_account_id, amount) "
                    "VALUES ('transfer', :bank_id, :card_id, '500.25')"
                ),
                {"bank_id": bank_id, "card_id": card_id},
            )
    finally:
        engine.dispose()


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


def test_account_live_balance_and_archive_protection(client: TestClient, test_db_url: str) -> None:
    bank = client.post(
        "/api/v1/accounts",
        json={"name": "銀行戶口", "account_type": "bank", "initial_balance": "1000.00"},
    ).json()
    card = client.post(
        "/api/v1/accounts",
        json={"name": "信用卡", "account_type": "credit_card", "initial_balance": "0.00"},
    ).json()

    _seed_transactions_table(test_db_url, bank_id=bank["id"], card_id=card["id"])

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
