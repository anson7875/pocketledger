"""Integration tests for Split Groups, Group Members, and Group Expenses API & PWA."""

import re

from fastapi.testclient import TestClient

EXTERNAL_URL_RE = re.compile(r"""(?:src|href)\s*=\s*["']https?://""", re.IGNORECASE)


def test_groups_members_and_expenses_api_lifecycle(client: TestClient) -> None:
    # Create group -> automatically provisions Self Member "我"
    grp_resp = client.post(
        "/api/v1/groups",
        json={"name": "週末聚餐", "member_names": ["Alex", "Ben"]},
    )
    assert grp_resp.status_code == 201
    grp = grp_resp.json()
    assert grp["currency"] == "HKD"
    assert len(grp["members"]) == 3
    self_member = next(m for m in grp["members"] if m["is_self"] is True)
    assert self_member["name"] == "我"
    alex = next(m for m in grp["members"] if m["name"] == "Alex")
    ben = next(m for m in grp["members"] if m["name"] == "Ben")

    # Rename Self Member & group
    assert (
        client.patch(
            f"/api/v1/groups/{grp['id']}/members/{self_member['id']}",
            json={"name": "Anson"},
        ).json()["name"]
        == "Anson"
    )
    assert (
        client.patch(f"/api/v1/groups/{grp['id']}", json={"name": "星期六聚餐"}).json()["name"]
        == "星期六聚餐"
    )

    # Cannot delete Self Member
    assert (
        client.delete(f"/api/v1/groups/{grp['id']}/members/{self_member['id']}").status_code == 400
    )

    # Add & delete unused member
    chris = client.post(
        f"/api/v1/groups/{grp['id']}/members",
        json={"name": "Chris"},
    ).json()
    assert client.delete(f"/api/v1/groups/{grp['id']}/members/{chris['id']}").status_code == 204

    # Reject float in total_amount
    assert (
        client.post(
            f"/api/v1/groups/{grp['id']}/expenses",
            json={
                "payer_member_id": self_member["id"],
                "description": "浮點錯誤",
                "total_amount": 100.5,
                "splits": [{"member_id": self_member["id"]}],
            },
        ).status_code
        == 422
    )

    # Create Equal Integer-Default expense: HK$100 / 3 -> Anson 32.00, Alex 34.00, Ben 34.00
    exp_resp = client.post(
        f"/api/v1/groups/{grp['id']}/expenses",
        json={
            "payer_member_id": self_member["id"],
            "description": "宵夜糖水",
            "total_amount": "100",
            "split_mode": "equal",
            "rounding_mode": "integer",
            "occurred_on": "2026-12-01",
            "splits": [
                {"member_id": self_member["id"]},
                {"member_id": alex["id"]},
                {"member_id": ben["id"]},
            ],
        },
    )
    assert exp_resp.status_code == 201
    exp = exp_resp.json()
    split_map = {s["member_id"]: s["share_amount"] for s in exp["splits"]}
    assert split_map == {
        self_member["id"]: "32.00",
        alex["id"]: "34.00",
        ben["id"]: "34.00",
    }

    # Member referenced in Group Expense cannot be deleted
    assert client.delete(f"/api/v1/groups/{grp['id']}/members/{alex['id']}").status_code == 409

    # Update expense to exact_cent mode -> 33.34 / 33.33 / 33.33
    upd_resp = client.patch(
        f"/api/v1/groups/{grp['id']}/expenses/{exp['id']}",
        json={"rounding_mode": "exact_cent"},
    )
    assert upd_resp.status_code == 200
    upd_map = {s["member_id"]: s["share_amount"] for s in upd_resp.json()["splits"]}
    assert upd_map == {
        self_member["id"]: "33.34",
        alex["id"]: "33.33",
        ben["id"]: "33.33",
    }

    # Exact mode mismatch rejected with 400
    bad_exact = client.post(
        f"/api/v1/groups/{grp['id']}/expenses",
        json={
            "payer_member_id": alex["id"],
            "description": "錯誤加總",
            "total_amount": "200",
            "split_mode": "exact",
            "splits": [
                {"member_id": self_member["id"], "exact_amount": "100"},
                {"member_id": alex["id"], "exact_amount": "90"},
            ],
        },
    )
    assert bad_exact.status_code == 400

    # Delete expense & group cleanly under FK constraints
    assert client.delete(f"/api/v1/groups/{grp['id']}/expenses/{exp['id']}").status_code == 204
    assert client.delete(f"/api/v1/groups/{grp['id']}").status_code == 204


def test_groups_and_detail_pwa_htmx_flows(client: TestClient) -> None:
    page = client.get("/groups")
    assert page.status_code == 200
    assert "建立分帳群組" in page.text
    assert EXTERNAL_URL_RE.search(page.text) is None

    # Create group via HTMX
    created_html = client.post(
        "/groups/create",
        data={"name": "燒肉聚會", "self_name": "我", "member_names": "Alex, Ben"},
    )
    assert created_html.status_code == 200
    assert "燒肉聚會" in created_html.text

    groups = client.get("/api/v1/groups").json()
    group_id = groups[0]["id"]

    detail_page = client.get(f"/groups/{group_id}")
    assert detail_page.status_code == 200
    assert "燒肉聚會" in detail_page.text
    assert "我" in detail_page.text
    assert "Alex" in detail_page.text
    assert EXTERNAL_URL_RE.search(detail_page.text) is None

    detail = client.get(f"/api/v1/groups/{group_id}").json()
    member_ids = [str(m["id"]) for m in detail["members"]]
    self_id = str(next(m["id"] for m in detail["members"] if m["is_self"]))

    # Create HK$100 equal expense via HTMX -> shows 32.00 & 34.00 pills
    exp_html = client.post(
        f"/groups/{group_id}/expenses/create",
        data={
            "description": "糖水",
            "total_amount": "100",
            "payer_member_id": self_id,
            "split_mode": "equal",
            "occurred_on": "2026-12-01",
            "participant_ids": member_ids,
        },
    )
    assert exp_html.status_code == 200
    assert "糖水" in exp_html.text
    assert "HK$ 32.00" in exp_html.text
    assert "HK$ 34.00" in exp_html.text

    # Edit expense to exact_cent via HTMX
    exp_id = client.get(f"/api/v1/groups/{group_id}").json()["expenses"][0]["id"]
    edited_html = client.post(
        f"/groups/{group_id}/expenses/{exp_id}/edit",
        data={
            "description": "糖水（精確）",
            "total_amount": "100",
            "payer_member_id": self_id,
            "split_mode": "equal",
            "use_exact_cent": "true",
            "occurred_on": "2026-12-01",
            "participant_ids": member_ids,
        },
    )
    assert edited_html.status_code == 200
    assert "HK$ 33.34" in edited_html.text
    assert "HK$ 33.33" in edited_html.text

    # Delete expense via HTMX
    del_html = client.post(f"/groups/{group_id}/expenses/{exp_id}/delete")
    assert del_html.status_code == 200
    assert "糖水（精確）" not in del_html.text
