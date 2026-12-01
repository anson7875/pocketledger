"""Integration tests for /api/v1/transactions and /api/v1/overview."""

from fastapi.testclient import TestClient


def _setup_accounts_and_categories(
    client: TestClient,
) -> tuple[int, int, int, int, int]:
    bank = client.post(
        "/api/v1/accounts",
        json={"name": "HSBC", "account_type": "bank", "initial_balance": "10000.00"},
    ).json()
    card = client.post(
        "/api/v1/accounts",
        json={"name": "Visa", "account_type": "credit_card", "initial_balance": "0.00"},
    ).json()
    expense_cats = client.get("/api/v1/categories", params={"category_type": "expense"}).json()
    income_cats = client.get("/api/v1/categories", params={"category_type": "income"}).json()
    dining_id = next(c["id"] for c in expense_cats if c["name"] == "餐飲")
    transit_id = next(c["id"] for c in expense_cats if c["name"] == "交通")
    salary_id = next(c["id"] for c in income_cats if c["name"] == "薪資")
    return bank["id"], card["id"], dining_id, transit_id, salary_id


def test_transactions_crud_validation_and_credit_card_payoff(client: TestClient) -> None:
    bank_id, card_id, dining_id, _, salary_id = _setup_accounts_and_categories(client)

    # Reject float & non-positive amount
    assert (
        client.post(
            "/api/v1/transactions",
            json={
                "transaction_type": "expense",
                "account_id": bank_id,
                "category_id": dining_id,
                "amount": 50.5,
            },
        ).status_code
        == 422
    )
    assert (
        client.post(
            "/api/v1/transactions",
            json={
                "transaction_type": "expense",
                "account_id": bank_id,
                "category_id": dining_id,
                "amount": "0",
            },
        ).status_code
        == 400
    )

    # Reject mismatched category type
    assert (
        client.post(
            "/api/v1/transactions",
            json={
                "transaction_type": "expense",
                "account_id": bank_id,
                "category_id": salary_id,
                "amount": "100",
            },
        ).status_code
        == 400
    )

    # Reject same-account transfer
    assert (
        client.post(
            "/api/v1/transactions",
            json={
                "transaction_type": "transfer",
                "account_id": bank_id,
                "to_account_id": bank_id,
                "amount": "100",
            },
        ).status_code
        == 400
    )

    # Credit card expense -600.00
    exp = client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "expense",
            "account_id": card_id,
            "category_id": dining_id,
            "amount": "600.00",
            "occurred_on": "2026-12-01",
            "note": "聚餐",
        },
    )
    assert exp.status_code == 201
    exp_id = exp.json()["id"]
    assert client.get(f"/api/v1/accounts/{card_id}").json()["balance"] == "-600.00"

    # Pay down credit card via Bank -> Credit Card transfer 600.00
    xfer = client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "transfer",
            "account_id": bank_id,
            "to_account_id": card_id,
            "amount": "600.00",
            "occurred_on": "2026-12-02",
            "note": "繳卡費",
        },
    )
    assert xfer.status_code == 201
    assert client.get(f"/api/v1/accounts/{card_id}").json()["balance"] == "0.00"
    assert client.get(f"/api/v1/accounts/{bank_id}").json()["balance"] == "9400.00"

    # Update expense amount and verify balance updates
    patch_resp = client.patch(
        f"/api/v1/transactions/{exp_id}",
        json={"amount": "750.00", "note": "聚餐加點"},
    )
    assert patch_resp.status_code == 200
    assert patch_resp.json()["amount"] == "750.00"
    assert client.get(f"/api/v1/accounts/{card_id}").json()["balance"] == "-150.00"

    # Delete transfer and verify balance updates
    del_resp = client.delete(f"/api/v1/transactions/{xfer.json()['id']}")
    assert del_resp.status_code == 204
    assert client.get(f"/api/v1/accounts/{bank_id}").json()["balance"] == "10000.00"
    assert client.get(f"/api/v1/accounts/{card_id}").json()["balance"] == "-750.00"


def test_monthly_overview_and_filters_exclude_transfers(client: TestClient) -> None:
    bank_id, card_id, dining_id, transit_id, salary_id = _setup_accounts_and_categories(client)

    # Immediately reflects initial balance before any transactions
    initial_overview = client.get("/api/v1/overview", params={"month": "2026-12"}).json()
    assert initial_overview["total_account_balance"] == "10000.00"
    assert initial_overview["total_income"] == "0.00"
    assert initial_overview["total_expenses"] == "0.00"

    # December transactions: +20000 income, -300 dining, -100 transit, 500 transfer
    client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "income",
            "account_id": bank_id,
            "category_id": salary_id,
            "amount": "20000.00",
            "occurred_on": "2026-12-01",
            "note": "十二月薪資",
        },
    )
    client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "expense",
            "account_id": card_id,
            "category_id": dining_id,
            "amount": "300.00",
            "occurred_on": "2026-12-05",
            "note": "拉麵",
        },
    )
    client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "expense",
            "account_id": bank_id,
            "category_id": transit_id,
            "amount": "100.00",
            "occurred_on": "2026-12-06",
            "note": "港鐵",
        },
    )
    client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "transfer",
            "account_id": bank_id,
            "to_account_id": card_id,
            "amount": "500.00",
            "occurred_on": "2026-12-07",
            "note": "還卡費",
        },
    )
    # November transaction should not leak into December totals
    client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "expense",
            "account_id": bank_id,
            "category_id": dining_id,
            "amount": "999.00",
            "occurred_on": "2026-11-28",
            "note": "上月消費",
        },
    )

    dec = client.get("/api/v1/overview", params={"month": "2026-12"}).json()
    # Active balance: 10000 + 20000 - 300 - 100 - 999 = 28601.00 (transfer is net zero)
    assert dec["total_account_balance"] == "28601.00"
    assert dec["total_income"] == "20000.00"
    assert dec["total_expenses"] == "400.00"
    assert dec["net_cash_flow"] == "19600.00"
    assert len(dec["category_breakdown"]) == 2
    assert dec["category_breakdown"][0]["category_name"] == "餐飲"
    assert dec["category_breakdown"][0]["percentage"] == "75.0"

    # Filtering by card account includes the incoming transfer
    card_txs = client.get(
        "/api/v1/transactions",
        params={"month": "2026-12", "account_id": card_id},
    ).json()
    assert len(card_txs) == 2
    assert {tx["transaction_type"] for tx in card_txs} == {"expense", "transfer"}
