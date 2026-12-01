"""Integration tests for /api/v1/categories, seeding, and archive protection."""

from fastapi.testclient import TestClient
from sqlalchemy import create_engine, text
from sqlalchemy.orm import sessionmaker

from pocketledger.services.categories import (
    DEFAULT_EXPENSE_CATEGORIES,
    DEFAULT_INCOME_CATEGORIES,
    seed_default_categories,
)


def test_startup_seeds_default_categories_idempotently(
    client: TestClient, test_db_url: str
) -> None:
    expense_resp = client.get("/api/v1/categories", params={"category_type": "expense"})
    assert expense_resp.status_code == 200
    expense_names = [item["name"] for item in expense_resp.json()]
    assert expense_names == list(DEFAULT_EXPENSE_CATEGORIES)

    income_resp = client.get("/api/v1/categories", params={"category_type": "income"})
    assert income_resp.status_code == 200
    income_names = [item["name"] for item in income_resp.json()]
    assert income_names == list(DEFAULT_INCOME_CATEGORIES)

    # Re-running seeding adds zero duplicates
    engine = create_engine(test_db_url)
    try:
        session_factory = sessionmaker(bind=engine)
        with session_factory() as db:
            assert seed_default_categories(db) == 0
    finally:
        engine.dispose()


def test_category_crud_rename_archive_and_delete(client: TestClient) -> None:
    created_resp = client.post(
        "/api/v1/categories",
        json={"name": "寵物", "category_type": "expense"},
    )
    assert created_resp.status_code == 201
    cat_id = created_resp.json()["id"]

    # Duplicate within same type returns 409
    dup_resp = client.post(
        "/api/v1/categories",
        json={"name": "寵物", "category_type": "expense"},
    )
    assert dup_resp.status_code == 409

    # Same name in different type (income) is allowed
    income_same_name = client.post(
        "/api/v1/categories",
        json={"name": "寵物", "category_type": "income"},
    )
    assert income_same_name.status_code == 201

    # Rename
    rename_resp = client.patch(f"/api/v1/categories/{cat_id}", json={"name": "毛孩照護"})
    assert rename_resp.status_code == 200
    assert rename_resp.json()["name"] == "毛孩照護"

    # Archive and unarchive
    arch_resp = client.post(f"/api/v1/categories/{cat_id}/archive")
    assert arch_resp.status_code == 200
    assert arch_resp.json()["is_archived"] is True

    active_expenses = client.get("/api/v1/categories", params={"category_type": "expense"}).json()
    assert all(item["id"] != cat_id for item in active_expenses)

    unarch_resp = client.post(f"/api/v1/categories/{cat_id}/unarchive")
    assert unarch_resp.status_code == 200
    assert unarch_resp.json()["is_archived"] is False

    # Unused category can be hard-deleted
    del_resp = client.delete(f"/api/v1/categories/{cat_id}")
    assert del_resp.status_code == 204


def test_category_referenced_by_transaction_cannot_be_deleted(
    client: TestClient, test_db_url: str
) -> None:
    categories = client.get("/api/v1/categories", params={"category_type": "expense"}).json()
    dining = next(item for item in categories if item["name"] == "餐飲")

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
            conn.execute(
                text(
                    "INSERT INTO transactions (transaction_type, account_id, category_id, amount) "
                    "VALUES ('expense', 1, :cat_id, '65.00')"
                ),
                {"cat_id": dining["id"]},
            )
    finally:
        engine.dispose()

    del_resp = client.delete(f"/api/v1/categories/{dining['id']}")
    assert del_resp.status_code == 409

    archive_resp = client.post(f"/api/v1/categories/{dining['id']}/archive")
    assert archive_resp.status_code == 200
    assert archive_resp.json()["is_archived"] is True
