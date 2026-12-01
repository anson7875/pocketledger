"""Tests for Monthly Budget, pure SVG Category Donut Chart, and dedicated /settings."""

import re
from datetime import date
from decimal import Decimal

from fastapi.testclient import TestClient

from pocketledger.domain.budget import BudgetStatus, compute_budget_summary
from pocketledger.domain.overview import compute_category_breakdown

EXTERNAL_URL_RE = re.compile(r"""https?://""", re.IGNORECASE)


def test_compute_budget_summary_statuses_and_decimal_precision() -> None:
    ok_summary = compute_budget_summary(Decimal("8000.00"), Decimal("2000.00"))
    assert ok_summary.remaining_amount == Decimal("6000.00")
    assert ok_summary.usage_percentage == Decimal("25.0")
    assert ok_summary.bar_width_percentage == Decimal("25.0")
    assert ok_summary.status == BudgetStatus.OK

    warn_summary = compute_budget_summary(Decimal("1000.00"), Decimal("850.00"))
    assert warn_summary.remaining_amount == Decimal("150.00")
    assert warn_summary.usage_percentage == Decimal("85.0")
    assert warn_summary.status == BudgetStatus.WARNING

    over_summary = compute_budget_summary(Decimal("1000.00"), Decimal("1250.00"))
    assert over_summary.remaining_amount == Decimal("-250.00")
    assert over_summary.usage_percentage == Decimal("125.0")
    assert over_summary.bar_width_percentage == Decimal("100.0")
    assert over_summary.status == BudgetStatus.EXCEEDED


def test_category_breakdown_donut_arc_geometry_sums_to_100() -> None:
    expenses = [
        (1, "餐飲", Decimal("100.00")),
        (2, "交通", Decimal("100.00")),
        (3, "購物", Decimal("100.00")),
    ]
    items = compute_category_breakdown(expenses, Decimal("300.00"))
    assert len(items) == 3
    assert sum(item.dash_length for item in items) == Decimal("100.0")
    assert items[0].dash_offset == Decimal("0.0")
    assert items[1].dash_offset == -items[0].dash_length
    assert items[2].dash_offset == -(items[0].dash_length + items[1].dash_length)
    assert len({item.color for item in items}) == 3


def test_budget_api_donut_chart_settings_split_and_backup(client: TestClient) -> None:
    # 1. Initially unset budget
    assert client.get("/api/v1/budget").json() == {"amount": None, "currency": "HKD"}

    # Reject float & non-positive values
    assert client.put("/api/v1/budget", json={"amount": 5000.0}).status_code == 422
    assert client.put("/api/v1/budget", json={"amount": "0"}).status_code == 400
    assert client.put("/api/v1/budget", json={"amount": "-100"}).status_code == 400

    # Create accounts & expenses across 2 categories
    acc = client.post(
        "/api/v1/accounts",
        json={"name": "現金", "account_type": "cash", "initial_balance": "5000.00"},
    ).json()
    cats = client.get("/api/v1/categories", params={"category_type": "expense"}).json()
    food_id = next(c["id"] for c in cats if c["name"] == "餐飲")
    traffic_id = next(c["id"] for c in cats if c["name"] == "交通")
    today_iso = date.today().isoformat()
    month_key = today_iso[:7]

    client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "expense",
            "account_id": acc["id"],
            "category_id": food_id,
            "amount": "600.00",
            "occurred_on": today_iso,
            "note": "聚餐",
        },
    )
    client.post(
        "/api/v1/transactions",
        json={
            "transaction_type": "expense",
            "account_id": acc["id"],
            "category_id": traffic_id,
            "amount": "300.00",
            "occurred_on": today_iso,
            "note": "八達通",
        },
    )

    # 2. Set Monthly Budget = 1000.00 -> 900.00 spent (90.0%, WARNING)
    put_res = client.put("/api/v1/budget", json={"amount": "1000.00"})
    assert put_res.status_code == 200
    assert put_res.json()["amount"] == "1000.00"

    ov_api = client.get("/api/v1/overview", params={"month": month_key}).json()
    assert ov_api["budget"]["budget_amount"] == "1000.00"
    assert ov_api["budget"]["spent_amount"] == "900.00"
    assert ov_api["budget"]["remaining_amount"] == "100.00"
    assert ov_api["budget"]["usage_percentage"] == "90.0"
    assert ov_api["budget"]["status"] == "warning"
    assert ov_api["category_breakdown"][0]["color"] == "#10B981"

    # 3. Overview HTML shows budget card + inline SVG Donut Chart + Zero CDN
    ov_html = client.get("/", params={"month": month_key})
    assert ov_html.status_code == 200
    assert "本月預算" in ov_html.text
    assert "接近預算" in ov_html.text
    assert "90.0%" in ov_html.text
    assert 'aria-label="分類支出佔比圓形圖"' in ov_html.text
    assert "stroke-dasharray=" in ov_html.text
    assert not EXTERNAL_URL_RE.search(ov_html.text)

    # 4. Update budget via PWA form on /overview/budget to exceeded (500) -> clear
    post_ov = client.post(
        "/overview/budget",
        data={"amount": "500", "month": month_key},
        follow_redirects=True,
    )
    assert post_ov.status_code == 200
    assert "已超支" in post_ov.text
    assert "180.0%" in post_ov.text

    # 5. Settings page manages budget while /accounts stays clean
    acct_page = client.get("/accounts")
    assert acct_page.status_code == 200
    assert "新增帳戶" in acct_page.text
    assert "前往設定：" in acct_page.text
    assert "每月預算設定" not in acct_page.text
    assert "新增自訂分類" not in acct_page.text

    settings_up = client.post("/settings/budget/update", data={"amount": "8000"})
    assert settings_up.status_code == 200
    assert "已更新每月預算為 HK$ 8,000.00" in settings_up.text

    # 6. Backup export -> clear -> restore preserves monthly_budget
    backup = client.get("/api/v1/backup/export").json()
    assert backup["monthly_budget"] == "8000.00"
    assert client.post("/api/v1/demo/clear", json={"confirm": True}).status_code == 200
    assert client.get("/api/v1/budget").json()["amount"] is None

    assert (
        client.post(
            "/api/v1/backup/restore",
            json={"confirm": True, "backup": backup},
        ).status_code
        == 200
    )
    assert client.get("/api/v1/budget").json()["amount"] == "8000.00"

    cleared = client.post("/settings/budget/clear")
    assert cleared.status_code == 200
    assert "已清除每月預算" in cleared.text
    assert client.get("/api/v1/budget").json()["amount"] is None
