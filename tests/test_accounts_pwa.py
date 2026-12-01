"""Integration tests for the Accounts & Categories HTMX PWA tab."""

import re

from fastapi.testclient import TestClient
from sqlalchemy import create_engine, text

EXTERNAL_URL_RE = re.compile(r"""(?:src|href)\s*=\s*["']https?://""", re.IGNORECASE)


def test_accounts_page_renders_seeded_categories_and_zero_cdn(client: TestClient) -> None:
    resp = client.get("/accounts")
    assert resp.status_code == 200
    html = resp.text
    assert "餐飲" in html
    assert "薪資" in html
    assert "新增帳戶" in html
    assert "新增自訂分類" in html
    assert EXTERNAL_URL_RE.search(html) is None


def test_accounts_and_categories_htmx_lifecycle(client: TestClient, test_db_url: str) -> None:
    # Create two accounts via HTMX form posts
    r1 = client.post(
        "/accounts/create",
        data={"name": "零用現金", "account_type": "cash", "initial_balance": "300"},
    )
    assert r1.status_code == 200
    assert "零用現金" in r1.text
    assert "HK$ 300.00" in r1.text

    r2 = client.post(
        "/accounts/create",
        data={"name": "八達通", "account_type": "e_wallet", "initial_balance": "150"},
    )
    assert r2.status_code == 200
    assert "HK$ 450.00" in r2.text

    accounts = client.get("/api/v1/accounts").json()
    octopus = next(a for a in accounts if a["name"] == "八達通")

    # Set default, edit, archive, unarchive
    r_def = client.post(f"/accounts/{octopus['id']}/default")
    assert r_def.status_code == 200
    assert "預設" in r_def.text

    r_edit = client.post(
        f"/accounts/{octopus['id']}/edit",
        data={"name": "八達通卡", "account_type": "e_wallet", "initial_balance": "200"},
    )
    assert r_edit.status_code == 200
    assert "八達通卡" in r_edit.text
    assert "HK$ 200.00" in r_edit.text

    r_arch = client.post(f"/accounts/{octopus['id']}/archive")
    assert r_arch.status_code == 200
    assert "已封存帳戶" in r_arch.text

    r_unarch = client.post(f"/accounts/{octopus['id']}/unarchive")
    assert r_unarch.status_code == 200
    assert "已恢復帳戶" in r_unarch.text

    # Category create & rename via HTMX
    c_create = client.post(
        "/categories/create",
        data={"name": "學習進修", "category_type": "expense"},
    )
    assert c_create.status_code == 200
    assert "學習進修" in c_create.text

    cats = client.get("/api/v1/categories", params={"category_type": "expense"}).json()
    study = next(c for c in cats if c["name"] == "學習進修")

    c_edit = client.post(f"/categories/{study['id']}/edit", data={"name": "技術書籍"})
    assert c_edit.status_code == 200
    assert "技術書籍" in c_edit.text

    # Simulate transaction referencing octopus & study category -> delete shows conflict notice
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
                    "VALUES ('expense', :aid, :cid, '50.00')"
                ),
                {"aid": octopus["id"], "cid": study["id"]},
            )
    finally:
        engine.dispose()

    del_acc = client.post(f"/accounts/{octopus['id']}/delete")
    assert del_acc.status_code == 200
    assert "請改用封存" in del_acc.text

    del_cat = client.post(f"/categories/{study['id']}/delete")
    assert del_cat.status_code == 200
    assert "請改用封存" in del_cat.text
