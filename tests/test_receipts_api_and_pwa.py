"""Integration tests for Receipt Scanning API, Merchant Rules API, and Mobile PWA routes."""

from pathlib import Path
from typing import cast

from fastapi import FastAPI
from fastapi.testclient import TestClient

from pocketledger.ocr import MAX_RECEIPT_IMAGE_BYTES


class _FakeOcrEngine:
    """Deterministic in-memory OCR stub verifying raw bytes never hit disk."""

    def __init__(self, lines: list[str]) -> None:
        self.lines = lines
        self.received_sizes: list[int] = []

    def extract_text_lines(self, image_bytes: bytes) -> list[str]:
        self.received_sizes.append(len(image_bytes))
        return list(self.lines)


def test_api_receipt_scan_image_text_confirm_and_merchant_rules(
    client: TestClient,
    tmp_path: Path,
) -> None:
    """Cover /api/v1/receipts/scan, /confirm, and /merchant-rules CRUD with fake OCR."""
    app = cast(FastAPI, client.app)
    fake_ocr = _FakeOcrEngine(
        [
            "WELLCOME SUPERMARKET HK",
            "2026-04-02",
            "VISA 4532 1234 5678 9012",
            "Octopus 12345678",
            "Tel: 9123 4567",
            "Fresh Milk 24.50",
            "Bread 15.50",
            "TOTAL HK$40.00",
        ]
    )
    app.state.ocr_engine = fake_ocr

    acc_resp = client.post(
        "/api/v1/accounts",
        json={
            "name": "日常錢包",
            "account_type": "cash",
            "currency": "HKD",
            "initial_balance": "300.00",
            "is_default": True,
        },
    )
    assert acc_resp.status_code == 201
    account_id = acc_resp.json()["id"]

    # Empty scan request is rejected cleanly
    empty_scan = client.post("/api/v1/receipts/scan")
    assert empty_scan.status_code == 400

    # Image upload scan runs in memory with zero files left in tmp_path
    before_files = set(tmp_path.rglob("*"))
    scan_img = client.post(
        "/api/v1/receipts/scan",
        files={"image": ("receipt.jpg", b"fake-jpeg-bytes", "image/jpeg")},
    )
    after_files = set(tmp_path.rglob("*"))
    assert scan_img.status_code == 200
    assert fake_ocr.received_sizes == [len(b"fake-jpeg-bytes")]
    assert before_files == after_files

    preview = scan_img.json()
    assert preview["merchant"] == "惠康 Wellcome"
    assert preview["total_amount"] == "40.00"
    assert preview["suggested_category_name"] == "日用"
    assert preview["duplicate_match"] is None
    assert "4532 1234" not in preview["masked_text"]
    assert "9123 4567" not in preview["masked_text"]
    assert preview["fingerprint"]

    # Confirm rejects float amount (Decimal discipline guardrail)
    float_confirm = client.post(
        "/api/v1/receipts/confirm",
        json={
            "account_id": account_id,
            "category_id": preview["suggested_category_id"],
            "amount": 40.0,
            "occurred_on": preview["occurred_on"],
            "note": preview["suggested_note"],
            "receipt_fingerprint": preview["fingerprint"],
        },
    )
    assert float_confirm.status_code == 422

    # Confirm with Decimal string saves Transaction + Receipt Fingerprint
    ok_confirm = client.post(
        "/api/v1/receipts/confirm",
        json={
            "account_id": account_id,
            "category_id": preview["suggested_category_id"],
            "amount": "40.00",
            "occurred_on": preview["occurred_on"],
            "note": preview["suggested_note"],
            "receipt_fingerprint": preview["fingerprint"],
        },
    )
    assert ok_confirm.status_code == 201
    created_tx = ok_confirm.json()
    assert created_tx["receipt_fingerprint"] == preview["fingerprint"]

    # Scanning matching receipt text detects duplicate_match pointing to created_tx
    scan_dup = client.post(
        "/api/v1/receipts/scan",
        data={"text": "\n".join(fake_ocr.lines)},
    )
    assert scan_dup.status_code == 200
    dup_preview = scan_dup.json()
    assert dup_preview["duplicate_match"] is not None
    assert dup_preview["duplicate_match"]["transaction_id"] == created_tx["id"]

    # Oversized upload fails gracefully before processing
    oversized = client.post(
        "/api/v1/receipts/scan",
        files={"image": ("huge.jpg", b"x" * (MAX_RECEIPT_IMAGE_BYTES + 10), "image/jpeg")},
    )
    assert oversized.status_code == 400

    # Merchant Category Rule REST CRUD
    list_rules = client.get("/api/v1/merchant-rules")
    assert list_rules.status_code == 200
    assert len(list_rules.json()) >= 10

    expense_cat = next(
        c
        for c in client.get("/api/v1/categories?category_type=expense").json()
        if c["name"] == "餐飲"
    )
    create_rule = client.post(
        "/api/v1/merchant-rules",
        json={"keyword": "TamJai", "category_id": expense_cat["id"], "priority": 250},
    )
    assert create_rule.status_code == 201
    rule_id = create_rule.json()["id"]

    conflict_rule = client.post(
        "/api/v1/merchant-rules",
        json={"keyword": "tamjai", "category_id": expense_cat["id"]},
    )
    assert conflict_rule.status_code == 409

    delete_rule = client.delete(f"/api/v1/merchant-rules/{rule_id}")
    assert delete_rule.status_code == 204


def test_pwa_receipt_scan_confirm_split_handoff_and_settings_rules(client: TestClient) -> None:
    """Exercise PWA /receipts/scan, duplicate warning confirm, /receipts/to-group, and /settings."""
    app = cast(FastAPI, client.app)
    app.state.ocr_engine = _FakeOcrEngine(
        [
            "7-ELEVEN HK",
            "2026-04-03",
            "Coffee 18.00",
            "TOTAL HK$18.00",
        ]
    )

    client.post(
        "/api/v1/accounts",
        json={
            "name": "現金",
            "account_type": "cash",
            "currency": "HKD",
            "initial_balance": "200.00",
            "is_default": True,
        },
    )
    group_resp = client.post(
        "/api/v1/groups",
        json={
            "name": "午飯分賬群組",
            "currency": "HKD",
            "members": [{"name": "我", "is_self": True}, {"name": "Alex", "is_self": False}],
        },
    )
    assert group_resp.status_code == 201
    group_id = group_resp.json()["id"]

    page = client.get("/receipts/scan")
    assert page.status_code == 200
    assert 'capture="environment"' in page.text
    assert "純本機記憶體 OCR 辨識，不留存原圖、不上傳雲端" in page.text

    # Scan via multipart image upload in PWA
    preview_resp = client.post(
        "/receipts/scan",
        files={"image": ("711.jpg", b"mock-image", "image/jpeg")},
    )
    assert preview_resp.status_code == 200
    assert "7-Eleven" in preview_resp.text
    assert "18.00" in preview_resp.text
    assert "疑似重複收據提醒" not in preview_resp.text

    # Extract account and category IDs from API to submit confirm form
    account_id = client.get("/api/v1/accounts").json()[0]["id"]
    cat_id = next(
        c
        for c in client.get("/api/v1/categories?category_type=expense").json()
        if c["name"] == "餐飲"
    )["id"]

    # Confirm twice to test fingerprint save and non-blocking duplicate warning
    scan_json = client.post(
        "/api/v1/receipts/scan",
        data={"text": "7-ELEVEN HK\n2026-04-03\nCoffee 18.00\nTOTAL HK$18.00"},
    ).json()
    fp = scan_json["fingerprint"]

    confirm_resp = client.post(
        "/receipts/confirm",
        data={
            "account_id": str(account_id),
            "category_id": str(cat_id),
            "amount": "18.00",
            "occurred_on": "2026-04-03",
            "note": "7-Eleven",
            "receipt_fingerprint": fp,
        },
    )
    assert confirm_resp.status_code == 200
    assert "已從收據成功記帳" in confirm_resp.text

    # Re-scan shows duplicate warning banner in preview partial
    dup_html = client.post(
        "/receipts/scan",
        data={"text": "7-ELEVEN HK\n2026-04-03\nCoffee 18.00\nTOTAL HK$18.00"},
    )
    assert dup_html.status_code == 200
    assert "疑似重複收據提醒" in dup_html.text

    # One-tap handoff to Split Group Expense form pre-fills inputs
    handoff = client.get(
        "/receipts/to-group",
        params={
            "group_id": str(group_id),
            "amount": "88.50",
            "note": "大家樂聚餐",
            "occurred_on": "2026-04-03",
        },
        follow_redirects=True,
    )
    assert handoff.status_code == 200
    assert 'value="88.50"' in handoff.text
    assert 'value="大家樂聚餐"' in handoff.text

    # Settings Merchant Rules HTMX create & delete
    settings_page = client.get("/settings")
    assert settings_page.status_code == 200
    assert "商戶自動分類規則" in settings_page.text

    created_rule_html = client.post(
        "/settings/merchant-rules/create",
        data={"keyword": "Donki Express", "category_id": str(cat_id)},
    )
    assert created_rule_html.status_code == 200
    assert "已新增商戶規則「Donki Express」" in created_rule_html.text

    rules = client.get("/api/v1/merchant-rules").json()
    created_rule_id = next(r["id"] for r in rules if r["keyword"] == "Donki Express")
    deleted_rule_html = client.post(f"/settings/merchant-rules/{created_rule_id}/delete")
    assert deleted_rule_html.status_code == 200
    assert "已刪除商戶分類規則" in deleted_rule_html.text


def test_foreign_receipt_scan_auto_fx_conversion_and_group_currency_handoff(
    client: TestClient,
) -> None:
    """Scan foreign JPY/EUR receipts, convert FX to HKD account, and hand off currency to group."""
    hkd_acc = client.post(
        "/api/v1/accounts",
        json={
            "name": "港幣銀行帳戶",
            "account_type": "bank",
            "currency": "HKD",
            "initial_balance": "5000.00",
            "is_default": True,
        },
    ).json()
    group_resp = client.post(
        "/api/v1/groups",
        json={
            "name": "大阪自由行",
            "currency": "HKD",
            "members": [{"name": "我", "is_self": True}, {"name": "Ken", "is_self": False}],
        },
    )
    assert group_resp.status_code == 201
    group_id = group_resp.json()["id"]

    # Scan Japanese receipt -> detects JPY and computes HKD FX preview
    jpy_scan = client.post(
        "/api/v1/receipts/scan",
        data={
            "text": "\n".join(
                [
                    "LAWSON OSAKA",
                    "2026-05-10",
                    "おにぎり  ¥200",
                    "お茶  ¥150",
                    "合計  ¥350",
                ]
            )
        },
    )
    assert jpy_scan.status_code == 200
    jpy_preview = jpy_scan.json()
    assert jpy_preview["currency"] == "JPY"
    assert jpy_preview["total_amount"] == "350.00"
    assert jpy_preview["base_currency"] == "HKD"
    assert jpy_preview["fx_rate"] == "0.052000"
    assert jpy_preview["converted_base_amount"] == "18.20"

    cat_id = jpy_preview["suggested_category_id"] or next(
        c["id"] for c in client.get("/api/v1/categories?category_type=expense").json()
    )

    # Confirm into HKD account converts 350.00 JPY -> 18.20 HKD and preserves original note tag
    confirm_converted = client.post(
        "/api/v1/receipts/confirm",
        json={
            "account_id": hkd_acc["id"],
            "category_id": cat_id,
            "amount": "350.00",
            "occurred_on": "2026-05-10",
            "note": "LAWSON OSAKA",
            "receipt_fingerprint": jpy_preview["fingerprint"],
            "receipt_currency": "JPY",
            "convert_to_account_currency": True,
        },
    )
    assert confirm_converted.status_code == 201
    saved = confirm_converted.json()
    assert saved["amount"] == "18.20"
    assert saved["currency"] == "HKD"
    assert "JPY 350.00" in saved["note"]

    # Confirm with convert_to_account_currency=False keeps raw entered amount
    confirm_raw = client.post(
        "/api/v1/receipts/confirm",
        json={
            "account_id": hkd_acc["id"],
            "category_id": cat_id,
            "amount": "18.20",
            "occurred_on": "2026-05-11",
            "note": "Manual HKD override",
            "receipt_currency": "JPY",
            "convert_to_account_currency": False,
        },
    )
    assert confirm_raw.status_code == 201
    assert confirm_raw.json()["amount"] == "18.20"
    assert "JPY" not in confirm_raw.json()["note"]

    # PWA scan renders FX banner and passes prefill_currency to group detail page
    pwa_preview = client.post(
        "/receipts/scan",
        data={
            "text": "FRESSNAPF GMBH\n04.12.2020\nSUMME EUR 34,09",
        },
    )
    assert pwa_preview.status_code == 200
    assert "約合 HK$ 286.36" in pwa_preview.text
    assert "自動以匯率換算為帳戶幣別入帳" in pwa_preview.text
    assert 'name="currency" value="EUR"' in pwa_preview.text

    handoff = client.get(
        "/receipts/to-group",
        params={
            "group_id": str(group_id),
            "currency": "EUR",
            "amount": "34.09",
            "note": "FRESSNAPF GMBH",
            "occurred_on": "2020-12-04",
        },
        follow_redirects=True,
    )
    assert handoff.status_code == 200
    assert 'value="34.09"' in handoff.text
    assert 'value="FRESSNAPF GMBH"' in handoff.text
    assert '<option value="EUR" selected' in handoff.text

    # Supported currency notice on scanner page + estimated total warning when 合計 is unreadable
    scan_page = client.get("/receipts/scan")
    assert scan_page.status_code == 200
    assert "支援自動辨識幣別" in scan_page.text

    est_api = client.post(
        "/api/v1/receipts/scan",
        data={
            "text": "054205 海苔 ￥210\n021006 舞茸 ￥150\n---\n合計 ￥0.402",
        },
    ).json()
    assert est_api["total_is_estimated"] is True
    assert est_api["total_amount"] == "360.00"

    est_pwa = client.post(
        "/receipts/scan",
        data={
            "text": "054205 海苔 ￥210\n021006 舞茸 ￥150\n---\n合計 ￥0.402",
        },
    )
    assert est_pwa.status_code == 200
    assert "未清楚辨識到收據「合計」行" in est_pwa.text
