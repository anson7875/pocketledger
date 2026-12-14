"""Integration tests for multi-currency split groups, Alembic 0010, and v1 backup interop."""

import re
from datetime import date
from decimal import Decimal
from pathlib import Path

from alembic import command
from alembic.config import Config
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, inspect, text
from sqlalchemy.orm import Session

from pocketledger.db.migrations import _find_alembic_ini
from pocketledger.db.models import AccountType, CategoryType, RoundingMode, SplitMode
from pocketledger.domain.splitting import SplitInput
from pocketledger.services import accounts as account_service
from pocketledger.services import backup as backup_service
from pocketledger.services import categories as category_service
from pocketledger.services import fx as fx_service
from pocketledger.services import groups as group_service
from pocketledger.services import settlements as settlement_service


def test_alembic_0010_upgrades_and_backfills_existing_splits(tmp_path: Path) -> None:
    db_file = tmp_path / "upgrade_0010.db"
    db_url = f"sqlite:///{db_file.as_posix()}"

    alembic_ini = _find_alembic_ini()
    cfg = Config(str(alembic_ini))
    cfg.set_main_option("script_location", str(alembic_ini.parent / "alembic"))
    cfg.set_main_option("sqlalchemy.url", db_url)

    command.upgrade(cfg, "0009_create_exchange_rates_and_tx_fx_columns")

    engine = create_engine(db_url)
    try:
        with engine.begin() as conn:
            conn.execute(
                text(
                    "INSERT INTO split_groups (id, name, currency, created_at, updated_at) "
                    "VALUES (1, '西貢聚餐', 'HKD', '2026-12-01 00:00:00', '2026-12-01 00:00:00')"
                )
            )
            conn.execute(
                text(
                    "INSERT INTO group_members "
                    "(id, group_id, name, is_self, created_at, updated_at) "
                    "VALUES (1, 1, '我', 1, '2026-12-01 00:00:00', '2026-12-01 00:00:00'), "
                    "(2, 1, '阿明', 0, '2026-12-01 00:00:00', '2026-12-01 00:00:00')"
                )
            )
            conn.execute(
                text(
                    "INSERT INTO group_expenses "
                    "(id, group_id, payer_member_id, description, total_amount, currency, "
                    "split_mode, rounding_mode, occurred_on, created_at, updated_at) "
                    "VALUES (1, 1, 1, '海鮮午餐', '300.00', 'HKD', 'equal', 'integer', "
                    "'2026-12-01', '2026-12-01 00:00:00', '2026-12-01 00:00:00')"
                )
            )
            conn.execute(
                text(
                    "INSERT INTO expense_splits "
                    "(id, group_expense_id, member_id, share_amount, share_weight) "
                    "VALUES (1, 1, 1, '150.00', NULL), (2, 1, 2, '150.00', NULL)"
                )
            )

        command.upgrade(cfg, "head")

        with engine.connect() as conn:
            exp_cols = {c["name"] for c in inspect(conn).get_columns("group_expenses")}
            split_cols = {c["name"] for c in inspect(conn).get_columns("expense_splits")}
            assert {"fx_rate", "group_amount"}.issubset(exp_cols)
            assert "original_share_amount" in split_cols

            exp_row = conn.execute(
                text("SELECT total_amount, fx_rate, group_amount FROM group_expenses WHERE id = 1")
            ).one()
            assert exp_row[0] == "300.00"
            assert exp_row[1] == "1.000000"
            assert exp_row[2] == "300.00"

            orig_shares: list[str | None] = list(
                conn.execute(
                    text("SELECT original_share_amount FROM expense_splits ORDER BY id ASC")
                ).scalars()
            )
            assert orig_shares == [None, None]

        command.downgrade(cfg, "0009_create_exchange_rates_and_tx_fx_columns")
        with engine.connect() as conn:
            exp_cols_after = {c["name"] for c in inspect(conn).get_columns("group_expenses")}
            split_cols_after = {c["name"] for c in inspect(conn).get_columns("expense_splits")}
            assert "fx_rate" not in exp_cols_after
            assert "group_amount" not in exp_cols_after
            assert "original_share_amount" not in split_cols_after
    finally:
        engine.dispose()


def test_multi_currency_trip_workflow_api_settlements_and_synced_share(
    client: TestClient,
    test_db_url: str,
) -> None:
    engine = create_engine(test_db_url)
    try:
        with Session(engine) as db_session:
            category_service.seed_default_categories(db_session)
            account = account_service.create_account(
                db_session,
                name="現金錢包",
                account_type=AccountType.CASH,
                currency="HKD",
                initial_balance=Decimal("5000.00"),
                is_default=True,
            )
            fx_service.seed_default_exchange_rates(
                db_session, base_currency="HKD", as_of_date=date(2026, 12, 10)
            )
            fx_service.upsert_exchange_rate(
                db_session,
                from_currency="JPY",
                to_currency="HKD",
                rate=Decimal("0.052000"),
                as_of_date=date(2026, 12, 10),
                source="manual",
            )
            cash_id = account.id
            exp_cats = category_service.list_categories(
                db_session, category_type=CategoryType.EXPENSE
            )
            food_cat_id = exp_cats[0].id
    finally:
        engine.dispose()

    group_resp = client.post(
        "/api/v1/groups",
        json={"name": "東京之旅", "member_names": ["阿明", "嘉欣"], "currency": "HKD"},
    )
    assert group_resp.status_code == 201
    group_data = group_resp.json()
    group_id = group_data["id"]
    members_by_name = {m["name"]: m["id"] for m in group_data["members"]}
    self_id = members_by_name["我"]
    ming_id = members_by_name["阿明"]
    kayan_id = members_by_name["嘉欣"]

    # 1. Pre-trip HKD flight paid by 我 (equal split 3000 / 3 = 1000 each)
    flight_resp = client.post(
        f"/api/v1/groups/{group_id}/expenses",
        json={
            "payer_member_id": self_id,
            "description": "東京機票",
            "total_amount": "3000.00",
            "currency": "HKD",
            "split_mode": "equal",
            "rounding_mode": "integer",
            "occurred_on": "2026-12-10",
            "splits": [{"member_id": self_id}, {"member_id": ming_id}, {"member_id": kayan_id}],
            "sync_personal_share": True,
            "personal_account_id": cash_id,
            "personal_category_id": food_cat_id,
        },
    )
    assert flight_resp.status_code == 201
    flight = flight_resp.json()
    assert flight["currency"] == "HKD"
    assert flight["fx_rate"] == "1.000000"
    assert flight["group_amount"] == "3000.00"
    assert flight["group_currency"] == "HKD"
    assert all(sp["original_share_amount"] is None for sp in flight["splits"])

    # 2. Tokyo dinner in JPY (auto-resolves 0.052000 rate -> JPY 12000 * 0.052 = HKD 624.00)
    # Paid by 阿明, exact split in JPY: 我 5000, 阿明 4000, 嘉欣 3000
    # HKD integer-default: 非付款人(我,嘉欣) ceil -> 我 260, 嘉欣 156, 付款人(阿明) absorbs 208
    dinner_resp = client.post(
        f"/api/v1/groups/{group_id}/expenses",
        json={
            "payer_member_id": ming_id,
            "description": "銀座燒肉",
            "total_amount": "12000.00",
            "currency": "JPY",
            "split_mode": "exact",
            "rounding_mode": "integer",
            "occurred_on": "2026-12-10",
            "splits": [
                {"member_id": self_id, "exact_amount": "5000.00"},
                {"member_id": ming_id, "exact_amount": "4000.00"},
                {"member_id": kayan_id, "exact_amount": "3000.00"},
            ],
            "sync_personal_share": True,
            "personal_account_id": cash_id,
            "personal_category_id": food_cat_id,
        },
    )
    assert dinner_resp.status_code == 201
    dinner = dinner_resp.json()
    assert dinner["currency"] == "JPY"
    assert dinner["fx_rate"] == "0.052000"
    assert dinner["group_amount"] == "624.00"
    dinner_splits = {sp["member_id"]: sp for sp in dinner["splits"]}
    assert dinner_splits[self_id]["original_share_amount"] == "5000.00"
    assert dinner_splits[ming_id]["original_share_amount"] == "4000.00"
    assert dinner_splits[kayan_id]["original_share_amount"] == "3000.00"
    assert dinner_splits[self_id]["share_amount"] == "260.00"
    assert dinner_splits[ming_id]["share_amount"] == "208.00"
    assert dinner_splits[kayan_id]["share_amount"] == "156.00"

    # Synced personal share must be recorded in group currency (HKD 260.00), NOT JPY 260.00!
    tx_resp = client.get("/api/v1/transactions")
    assert tx_resp.status_code == 200
    dinner_tx = next(t for t in tx_resp.json() if t["id"] == dinner["synced_transaction_id"])
    assert dinner_tx["amount"] == "260.00"
    assert dinner_tx["currency"] == "HKD"
    assert dinner_tx["fx_rate"] == "1.000000"
    assert dinner_tx["base_amount"] == "260.00"

    # 3. USD eSIM paid by 嘉欣 with explicit bank-billed group_amount override (315 HKD)
    esim_resp = client.post(
        f"/api/v1/groups/{group_id}/expenses",
        json={
            "payer_member_id": kayan_id,
            "description": "日本 eSIM 卡",
            "total_amount": "40.00",
            "currency": "USD",
            "group_amount": "315.00",
            "split_mode": "equal",
            "rounding_mode": "integer",
            "occurred_on": "2026-12-10",
            "splits": [{"member_id": self_id}, {"member_id": ming_id}, {"member_id": kayan_id}],
        },
    )
    assert esim_resp.status_code == 201
    esim = esim_resp.json()
    assert esim["currency"] == "USD"
    assert esim["fx_rate"] == "7.875000"
    assert esim["group_amount"] == "315.00"

    # Patch description only on USD eSIM -> preserves explicit HKD 315.00 bank override
    patch_esim = client.patch(
        f"/api/v1/groups/{group_id}/expenses/{esim['id']}",
        json={"description": "東京旅遊 eSIM 卡"},
    )
    assert patch_esim.status_code == 200
    assert patch_esim.json()["group_amount"] == "315.00"
    assert patch_esim.json()["fx_rate"] == "7.875000"

    # Patch description only on JPY dinner (splits omitted) -> preserves JPY splits
    patch_dinner = client.patch(
        f"/api/v1/groups/{group_id}/expenses/{dinner['id']}",
        json={"description": "銀座和牛燒肉"},
    )
    assert patch_dinner.status_code == 200
    patched_splits = {sp["member_id"]: sp for sp in patch_dinner.json()["splits"]}
    assert patched_splits[self_id]["original_share_amount"] == "5000.00"
    assert patched_splits[self_id]["share_amount"] == "260.00"

    # Verify total_spent & single-currency HKD Settlement Plan
    # Totals: HKD 3000 + 624 + 315 = 3939.00
    # Balances:
    # 我: paid 3000, shares (1000 + 260 + 105 = 1365) -> +1635.00
    # 阿明: paid 624, shares (1000 + 208 + 105 = 1313) -> -689.00
    # 嘉欣: paid 315, shares (1000 + 156 + 105 = 1261) -> -946.00
    detail_resp = client.get(f"/api/v1/groups/{group_id}")
    assert detail_resp.status_code == 200
    assert detail_resp.json()["total_spent"] == "3939.00"

    settlements_resp = client.get(f"/api/v1/groups/{group_id}/settlements")
    assert settlements_resp.status_code == 200
    overview = settlements_resp.json()
    assert overview["currency"] == "HKD"
    assert overview["total_spent"] == "3939.00"
    bal_by_id = {b["member_id"]: b["net_balance"] for b in overview["balances"]}
    assert bal_by_id[self_id] == "1635.00"
    assert bal_by_id[ming_id] == "-689.00"
    assert bal_by_id[kayan_id] == "-946.00"
    transfers = overview["suggested_transfers"]
    assert len(transfers) == 2
    assert {(t["from_member_id"], t["to_member_id"], t["amount"]) for t in transfers} == {
        (kayan_id, self_id, "946.00"),
        (ming_id, self_id, "689.00"),
    }


def test_backup_v1_round_trip_and_legacy_backfill(test_db_url: str) -> None:
    engine = create_engine(test_db_url)
    try:
        with Session(engine) as db_session:
            category_service.seed_default_categories(db_session)
            account_service.create_account(
                db_session,
                name="現金錢包",
                account_type=AccountType.CASH,
                currency="HKD",
                initial_balance=Decimal("1000.00"),
                is_default=True,
            )
            fx_service.seed_default_exchange_rates(
                db_session, base_currency="HKD", as_of_date=date(2026, 12, 10)
            )

            grp = group_service.create_group(
                db_session,
                name="大阪旅行",
                member_names=["小美"],
                currency="HKD",
            )
            self_id = grp.members[0].id
            friend_id = grp.members[1].id

            created_exp = group_service.create_group_expense(
                db_session,
                grp.id,
                payer_member_id=self_id,
                description="環球影城門票",
                total_amount=Decimal("10000.00"),
                currency="JPY",
                fx_rate=Decimal("0.052500"),
                split_mode=SplitMode.EQUAL,
                rounding_mode=RoundingMode.INTEGER,
                splits=[
                    SplitInput(member_id=self_id),
                    SplitInput(member_id=friend_id),
                ],
                occurred_on=date(2026, 12, 10),
            )

            payload = backup_service.export_backup_payload(db_session, currency="HKD")
            assert payload["schema_version"] == 1
            exported_exp = payload["group_expenses"][0]  # type: ignore[index]
            assert exported_exp["currency"] == "JPY"
            assert exported_exp["fx_rate"] == "0.052500"
            assert exported_exp["group_amount"] == "525.00"
            assert all(
                sp["original_share_amount"] == "5000.00"
                for sp in payload["expense_splits"]  # type: ignore[attr-defined]
            )

            # Restore multi-currency payload cleanly
            summary = backup_service.restore_backup_payload(db_session, payload)
            assert summary.group_expenses_restored == 1
            restored_groups = group_service.list_groups(db_session)
            restored_detail = group_service.get_group(db_session, restored_groups[0].id)
            assert restored_detail.total_spent == Decimal("525.00")
            restored_exp = restored_detail.expenses[0]
            assert restored_exp.currency == "JPY"
            assert restored_exp.fx_rate == Decimal("0.052500")
            assert restored_exp.group_amount == Decimal("525.00")
            assert {sp.original_share_amount for sp in restored_exp.splits} == {Decimal("5000.00")}

            # Restore legacy v1 payload lacking fx_rate, group_amount, and original_share_amount
            legacy_payload = dict(payload)
            legacy_exp = {
                k: v for k, v in exported_exp.items() if k not in ("fx_rate", "group_amount")
            }
            legacy_exp["currency"] = "HKD"
            legacy_exp["total_amount"] = str(created_exp.group_amount)
            legacy_splits = [
                {k: v for k, v in sp.items() if k != "original_share_amount"}
                for sp in payload["expense_splits"]  # type: ignore[attr-defined]
            ]
            legacy_payload["group_expenses"] = [legacy_exp]
            legacy_payload["expense_splits"] = legacy_splits

            backup_service.restore_backup_payload(db_session, legacy_payload)
            legacy_restored = group_service.get_group(
                db_session, group_service.list_groups(db_session)[0].id
            )
            assert legacy_restored.expenses[0].fx_rate == Decimal("1.000000")
            assert legacy_restored.expenses[0].group_amount == Decimal("525.00")
            assert all(
                sp.original_share_amount is None for sp in legacy_restored.expenses[0].splits
            )
            settlement_ov = settlement_service.get_group_settlements(db_session, legacy_restored.id)
            assert settlement_ov.total_spent == Decimal("525.00")
    finally:
        engine.dispose()


def test_multi_currency_split_group_pwa_htmx_flows(
    client: TestClient,
    test_db_url: str,
) -> None:
    engine = create_engine(test_db_url)
    try:
        with Session(engine) as db_session:
            category_service.seed_default_categories(db_session)
            account = account_service.create_account(
                db_session,
                name="銀行戶口",
                account_type=AccountType.BANK,
                currency="HKD",
                initial_balance=Decimal("10000.00"),
                is_default=True,
            )
            fx_service.seed_default_exchange_rates(
                db_session, base_currency="HKD", as_of_date=date(2026, 12, 10)
            )
            fx_service.upsert_exchange_rate(
                db_session,
                from_currency="JPY",
                to_currency="HKD",
                rate=Decimal("0.052000"),
                as_of_date=date(2026, 12, 10),
                source="manual",
            )
            cash_id = account.id
            food_cat_id = category_service.list_categories(
                db_session, category_type=CategoryType.EXPENSE
            )[0].id
    finally:
        engine.dispose()

    # Create trip group with settlement currency selector
    create_grp = client.post(
        "/groups/create",
        data={
            "name": "關西之旅",
            "self_name": "我",
            "member_names": "阿明, 嘉欣",
            "currency": "HKD",
        },
    )
    assert create_grp.status_code == 200
    assert "關西之旅" in create_grp.text
    assert "PocketLedger" not in create_grp.text

    groups_data = client.get("/api/v1/groups").json()
    group_id = groups_data[0]["id"]
    detail = client.get(f"/api/v1/groups/{group_id}").json()
    members_by_name = {m["name"]: m["id"] for m in detail["members"]}
    self_id = members_by_name["我"]
    ming_id = members_by_name["阿明"]
    kayan_id = members_by_name["嘉欣"]

    # Create JPY EXACT dinner via HTMX form with synced personal share
    create_jpy = client.post(
        f"/groups/{group_id}/expenses/create",
        data={
            "payer_member_id": str(ming_id),
            "description": "道頓堀章魚燒",
            "currency": "JPY",
            "total_amount": "12000.00",
            "split_mode": "exact",
            "occurred_on": "2026-12-10",
            "participant_ids": [str(self_id), str(ming_id), str(kayan_id)],
            f"exact_{self_id}": "5000.00",
            f"exact_{ming_id}": "4000.00",
            f"exact_{kayan_id}": "3000.00",
            "sync_personal_share": "true",
            "personal_account_id": str(cash_id),
            "personal_category_id": str(food_cat_id),
        },
    )
    assert create_jpy.status_code == 200
    html_after_jpy = create_jpy.text
    assert "PocketLedger" not in html_after_jpy
    assert not re.search(r"""(?:src|href)\s*=\s*["']https?://""", html_after_jpy, re.IGNORECASE)
    assert "JPY → HKD" in html_after_jpy
    assert "JPY 12,000.00" in html_after_jpy
    assert "HK$ 624.00" in html_after_jpy
    # Remembers last_used_currency=JPY in create form and pre-fills original 5000.00 in edit form
    assert '<option value="JPY" selected>' in html_after_jpy
    assert 'value="5000.00"' in html_after_jpy

    # Create USD eSIM via HTMX with explicit bank-billed group_amount override
    create_usd = client.post(
        f"/groups/{group_id}/expenses/create",
        data={
            "payer_member_id": str(kayan_id),
            "description": "關西 eSIM",
            "currency": "USD",
            "total_amount": "40.00",
            "group_amount": "315.00",
            "split_mode": "equal",
            "occurred_on": "2026-12-10",
            "participant_ids": [str(self_id), str(ming_id), str(kayan_id)],
        },
    )
    assert create_usd.status_code == 200
    assert "USD → HKD" in create_usd.text
    assert "HK$ 315.00" in create_usd.text

    # Edit JPY expense via HTMX (update total to 15000 JPY) & verify synced personal tx updates
    refreshed = client.get(f"/api/v1/groups/{group_id}").json()
    jpy_exp = next(e for e in refreshed["expenses"] if e["currency"] == "JPY")
    edit_jpy = client.post(
        f"/groups/{group_id}/expenses/{jpy_exp['id']}/edit",
        data={
            "payer_member_id": str(ming_id),
            "description": "道頓堀章魚燒大餐",
            "currency": "JPY",
            "total_amount": "15000.00",
            "split_mode": "exact",
            "occurred_on": "2026-12-10",
            "participant_ids": [str(self_id), str(ming_id), str(kayan_id)],
            f"exact_{self_id}": "6000.00",
            f"exact_{ming_id}": "5000.00",
            f"exact_{kayan_id}": "4000.00",
            "sync_personal_share": "true",
            "personal_account_id": str(cash_id),
            "personal_category_id": str(food_cat_id),
        },
    )
    assert edit_jpy.status_code == 200
    assert "道頓堀章魚燒大餐" in edit_jpy.text
    assert "HK$ 780.00" in edit_jpy.text

    txs = client.get("/api/v1/transactions").json()
    assert len(txs) == 1
    assert txs[0]["currency"] == "HKD"
    assert txs[0]["amount"] == "312.00"

    # Full page GET /groups/{id} stays Zero-CDN and clean
    full_page = client.get(f"/groups/{group_id}")
    assert full_page.status_code == 200
    assert "PocketLedger" not in full_page.text
    assert not re.search(r"""(?:src|href)\s*=\s*["']https?://""", full_page.text, re.IGNORECASE)

    # Delete JPY expense cascades synced personal tx
    del_jpy = client.post(f"/groups/{group_id}/expenses/{jpy_exp['id']}/delete")
    assert del_jpy.status_code == 200
    assert client.get("/api/v1/transactions").json() == []
