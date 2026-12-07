"""Integration tests for Recurring Income & Expense rules across API, PWA, and backups."""

import re
from datetime import date
from typing import Self

import pytest
from fastapi.testclient import TestClient

EXTERNAL_URL_RE = re.compile(r"""https?://""", re.IGNORECASE)


class _FixedDate(date):
    @classmethod
    def today(cls) -> Self:
        return cls(2026, 12, 1)


def test_recurring_rules_api_catchup_idempotency_pause_delete_and_backup(
    client: TestClient,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr("pocketledger.services.recurring.date", _FixedDate)
    bank = client.post(
        "/api/v1/accounts",
        json={
            "name": "發薪銀行",
            "account_type": "bank",
            "currency": "HKD",
            "initial_balance": "1000.00",
        },
    ).json()
    bank_id = bank["id"]

    income_cats = client.get("/api/v1/categories", params={"category_type": "income"}).json()
    salary_cat_id = next(c["id"] for c in income_cats if c["name"] == "薪資")

    # Reject float monetary amounts (422)
    bad_float = client.post(
        "/api/v1/recurring",
        json={
            "name": "每月發薪",
            "transaction_type": "income",
            "account_id": bank_id,
            "category_id": salary_cat_id,
            "amount": 25000.0,
            "frequency": "monthly_nth_weekday",
            "weekday": 0,
            "nth_weekday": 1,
            "start_on": "2026-10-01",
        },
    )
    assert bad_float.status_code == 422

    # Create future-dated 1st Monday salary rule starting 2026-10-01?
    # Note: 2026-10-01 is already <= today (2026-12-01), so creating it immediately
    # catches up Oct 5, Nov 2! Look: 2026-12 first Monday is 2026-12-07 (future on 2026-12-01).
    create_res = client.post(
        "/api/v1/recurring",
        json={
            "name": "公司月薪",
            "transaction_type": "income",
            "account_id": bank_id,
            "category_id": salary_cat_id,
            "amount": "20000.00",
            "frequency": "monthly_nth_weekday",
            "weekday": 0,
            "nth_weekday": 1,
            "start_on": "2026-10-01",
        },
    )
    assert create_res.status_code == 201, create_res.text
    rule = create_res.json()
    assert rule["schedule_label"] == "每月第 1 個星期一"
    assert rule["next_run_on"] == "2026-12-07"

    txs = client.get("/api/v1/transactions", params={"account_id": bank_id}).json()
    assert sorted(t["occurred_on"] for t in txs) == ["2026-10-05", "2026-11-02"]
    assert all(t["recurring_rule_id"] == rule["id"] for t in txs)

    # Idempotency: running run-due again up to 2026-11-30 creates 0 duplicates
    run_noop = client.post("/api/v1/recurring/run-due", params={"as_of": "2026-12-06"})
    assert run_noop.status_code == 200
    assert run_noop.json()["transactions_created"] == 0

    # Advancing as_of to 2027-01-10 catches up Dec 7 and Jan 4
    run_catchup = client.post("/api/v1/recurring/run-due", params={"as_of": "2027-01-10"})
    assert run_catchup.status_code == 200
    assert run_catchup.json()["transactions_created"] == 2

    rules_after = client.get("/api/v1/recurring").json()
    assert rules_after[0]["next_run_on"] == "2027-02-01"

    txs_after = client.get("/api/v1/transactions", params={"account_id": bank_id}).json()
    assert sorted(t["occurred_on"] for t in txs_after) == [
        "2026-10-05",
        "2026-11-02",
        "2026-12-07",
        "2027-01-04",
    ]
    accounts = client.get("/api/v1/accounts").json()
    assert accounts[0]["balance"] == "81000.00"

    # Pause rule -> advancing past next_run_on creates 0 new transactions
    pause_res = client.patch(f"/api/v1/recurring/{rule['id']}", json={"is_active": False})
    assert pause_res.status_code == 200
    assert pause_res.json()["is_active"] is False
    assert (
        client.post("/api/v1/recurring/run-due", params={"as_of": "2027-03-01"}).json()[
            "transactions_created"
        ]
        == 0
    )

    # Export backup -> clear all -> restore preserves recurring rule & transactions cleanly
    backup = client.get("/api/v1/backup/export").json()
    assert len(backup["recurring_rules"]) == 1
    assert client.post("/api/v1/demo/clear", json={"confirm": True}).status_code == 200
    restore = client.post("/api/v1/backup/restore", json={"confirm": True, "backup": backup})
    assert restore.status_code == 200
    assert restore.json()["recurring_rules_restored"] == 1
    restored_rules = client.get("/api/v1/recurring").json()
    assert len(restored_rules) == 1
    assert restored_rules[0]["name"] == "公司月薪"

    # Deleting rule keeps historical generated transactions intact
    del_res = client.delete(f"/api/v1/recurring/{restored_rules[0]['id']}")
    assert del_res.status_code == 204
    assert client.get("/api/v1/recurring").json() == []
    assert len(client.get("/api/v1/transactions").json()) == 4


def test_pwa_create_account_with_inline_recurring_and_badges(client: TestClient) -> None:
    income_cats = client.get("/api/v1/categories", params={"category_type": "income"}).json()
    salary_cat_id = next(int(c["id"]) for c in income_cats if c["name"] == "薪資")
    expense_cats = client.get("/api/v1/categories", params={"category_type": "expense"}).json()
    home_cat_id = next(int(c["id"]) for c in expense_cats if c["name"] == "居家")

    today = date.today()
    month_key = today.strftime("%Y-%m")

    # 1. Validation rollback: empty recurring name fails cleanly without creating an orphan account
    bad_create = client.post(
        "/accounts/create",
        data={
            "name": "失敗錢包",
            "account_type": "bank",
            "initial_balance": "500.00",
            "enable_recurring": "true",
            "recurring_transaction_type": "income",
            "recurring_name": "   ",
            "recurring_amount": "15000",
            "recurring_category_id": str(salary_cat_id),
            "recurring_frequency": "monthly_day",
            "recurring_day_of_month": str(today.day),
            "recurring_start_on": today.isoformat(),
        },
    )
    assert bad_create.status_code == 200
    assert "請輸入定期收支項目名稱" in bad_create.text
    assert client.get("/api/v1/accounts").json() == []

    # 2. Valid Account creation WITH due-today monthly recurring salary
    good_create = client.post(
        "/accounts/create",
        data={
            "name": "薪資主戶",
            "account_type": "bank",
            "initial_balance": "1000.00",
            "enable_recurring": "true",
            "recurring_transaction_type": "income",
            "recurring_name": "固定發薪",
            "recurring_amount": "30000.00",
            "recurring_category_id": str(salary_cat_id),
            "recurring_frequency": "monthly_day",
            "recurring_day_of_month": str(today.day),
            "recurring_start_on": today.isoformat(),
        },
    )
    assert good_create.status_code == 200
    assert "已新增帳戶「薪資主戶」並建立定期規則。" in good_create.text
    assert "固定發薪" in good_create.text
    assert "HK$ 31,000.00" in good_create.text
    assert not EXTERNAL_URL_RE.search(good_create.text)

    # 3. Overview & Transactions show "定期重複" badge
    overview = client.get("/", params={"month": month_key})
    assert overview.status_code == 200
    assert "定期重複" in overview.text
    assert "固定發薪" in overview.text
    assert not EXTERNAL_URL_RE.search(overview.text)

    tx_page = client.get("/transactions", params={"month": month_key})
    assert tx_page.status_code == 200
    assert "定期重複" in tx_page.text
    assert "固定發薪" in tx_page.text
    assert not EXTERNAL_URL_RE.search(tx_page.text)

    # 4. Standalone /recurring/create, toggle, and delete flows on /accounts
    acct_id = client.get("/api/v1/accounts").json()[0]["id"]
    add_rule = client.post(
        "/recurring/create",
        data={
            "account_id": str(acct_id),
            "transaction_type": "expense",
            "name": "固定房租",
            "amount": "8500",
            "category_id": str(home_cat_id),
            "frequency": "monthly_nth_weekday",
            "nth_weekday": "1",
            "weekday": "0",
            "start_on": today.isoformat(),
        },
    )
    assert add_rule.status_code == 200
    assert "固定房租" in add_rule.text
    assert "每月第 1 個星期一" in add_rule.text

    rent_rule_id = next(
        r["id"] for r in client.get("/api/v1/recurring").json() if r["name"] == "固定房租"
    )
    toggled = client.post(f"/recurring/{rent_rule_id}/toggle", data={"is_active": "false"})
    assert toggled.status_code == 200
    assert "已暫停定期規則「固定房租」" in toggled.text

    deleted = client.post(f"/recurring/{rent_rule_id}/delete")
    assert deleted.status_code == 200
    assert "已刪除定期規則" in deleted.text
