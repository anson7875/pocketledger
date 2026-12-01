"""Integration tests for Settlement Plans and Settlement Records across API and PWA."""

import re

from fastapi.testclient import TestClient

EXTERNAL_URL_RE = re.compile(r"""(?:src|href)\s*=\s*["']https?://""", re.IGNORECASE)


def test_settlements_api_lifecycle_and_member_protection(client: TestClient) -> None:
    grp = client.post(
        "/api/v1/groups",
        json={"name": "燒肉聚餐", "member_names": ["Alex", "Ben"]},
    ).json()
    group_id = grp["id"]
    self_id = next(m["id"] for m in grp["members"] if m["is_self"])
    alex_id = next(m["id"] for m in grp["members"] if m["name"] == "Alex")
    ben_id = next(m["id"] for m in grp["members"] if m["name"] == "Ben")

    # Self pays 600.00 split equally -> Alex and Ben owe 200.00 each
    client.post(
        f"/api/v1/groups/{group_id}/expenses",
        json={
            "payer_member_id": self_id,
            "description": "燒肉",
            "total_amount": "600.00",
            "split_mode": "equal",
            "splits": [
                {"member_id": self_id},
                {"member_id": alex_id},
                {"member_id": ben_id},
            ],
        },
    )

    overview = client.get(f"/api/v1/groups/{group_id}/settlements")
    assert overview.status_code == 200
    data = overview.json()
    bal_map = {b["member_id"]: b["net_balance"] for b in data["balances"]}
    assert bal_map == {self_id: "400.00", alex_id: "-200.00", ben_id: "-200.00"}
    assert len(data["suggested_transfers"]) == 2
    assert "Alex → 我：HK$ 200.00" in data["summary_text"]

    # Validation: reject float, non-positive amount, and same-member settlement
    assert (
        client.post(
            f"/api/v1/groups/{group_id}/settlements",
            json={"from_member_id": alex_id, "to_member_id": self_id, "amount": 200.0},
        ).status_code
        == 422
    )
    assert (
        client.post(
            f"/api/v1/groups/{group_id}/settlements",
            json={"from_member_id": alex_id, "to_member_id": self_id, "amount": "0"},
        ).status_code
        == 400
    )
    assert (
        client.post(
            f"/api/v1/groups/{group_id}/settlements",
            json={"from_member_id": alex_id, "to_member_id": alex_id, "amount": "100"},
        ).status_code
        == 400
    )

    # Record Alex's repayment
    rec_resp = client.post(
        f"/api/v1/groups/{group_id}/settlements",
        json={
            "from_member_id": alex_id,
            "to_member_id": self_id,
            "amount": "200.00",
            "settled_on": "2026-12-01",
            "note": "PayMe",
        },
    )
    assert rec_resp.status_code == 201
    rec_id = rec_resp.json()["id"]

    after_one = client.get(f"/api/v1/groups/{group_id}/settlements").json()
    bal_after = {b["member_id"]: b["net_balance"] for b in after_one["balances"]}
    assert bal_after == {self_id: "200.00", alex_id: "0.00", ben_id: "-200.00"}
    assert len(after_one["suggested_transfers"]) == 1
    assert after_one["suggested_transfers"][0]["from_member_id"] == ben_id

    # Original GroupExpense history remains untouched
    assert len(client.get(f"/api/v1/groups/{group_id}").json()["expenses"]) == 1

    # Delete settlement record -> restores Alex's debt
    assert client.delete(f"/api/v1/groups/{group_id}/settlements/{rec_id}").status_code == 204
    restored = client.get(f"/api/v1/groups/{group_id}/settlements").json()
    assert len(restored["suggested_transfers"]) == 2

    # Deleting a group containing settlement records succeeds cleanly
    assert (
        client.post(
            f"/api/v1/groups/{group_id}/settlements",
            json={"from_member_id": alex_id, "to_member_id": self_id, "amount": "200.00"},
        ).status_code
        == 201
    )
    assert client.delete(f"/api/v1/groups/{group_id}").status_code == 204


def test_settlements_pwa_mark_paid_and_undo_flows(client: TestClient) -> None:
    grp = client.post(
        "/api/v1/groups",
        json={"name": "日本之旅", "member_names": ["Alex"]},
    ).json()
    group_id = grp["id"]
    self_id = next(m["id"] for m in grp["members"] if m["is_self"])
    alex_id = next(m["id"] for m in grp["members"] if m["name"] == "Alex")

    client.post(
        f"/api/v1/groups/{group_id}/expenses",
        json={
            "payer_member_id": self_id,
            "description": "新幹線車票",
            "total_amount": "1000.00",
            "split_mode": "equal",
            "splits": [{"member_id": self_id}, {"member_id": alex_id}],
        },
    )

    page = client.get(f"/groups/{group_id}")
    assert page.status_code == 200
    assert "最少轉帳結算" in page.text
    assert "標記已還" in page.text
    assert "一鍵複製結算文字" in page.text
    assert "HK$ 500.00" in page.text
    assert EXTERNAL_URL_RE.search(page.text) is None

    # Trigger "標記已還" via HTMX
    settled_html = client.post(
        f"/groups/{group_id}/settlements/create",
        data={
            "from_member_id": str(alex_id),
            "to_member_id": str(self_id),
            "amount": "500.00",
            "settled_on": "2026-12-01",
        },
    )
    assert settled_html.status_code == 200
    assert "所有成員帳目已結清" in settled_html.text

    # Undo via HTMX
    rec_id = client.get(f"/api/v1/groups/{group_id}/settlements").json()["records"][0]["id"]
    undone_html = client.post(f"/groups/{group_id}/settlements/{rec_id}/delete")
    assert undone_html.status_code == 200
    assert "標記已還" in undone_html.text
