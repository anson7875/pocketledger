"""End-to-end offline verification for PocketLedger Phase 2 Receipt Scanning."""

import io
import re
from pathlib import Path

from fastapi.testclient import TestClient
from PIL import Image, ImageDraw, ImageFont

EXTERNAL_URL_RE = re.compile(r"https?://", re.IGNORECASE)


def _render_synthetic_wellcome_png() -> bytes:
    """Render a crisp Wellcome supermarket receipt PNG purely in memory."""
    font = ImageFont.load_default(size=28)
    img = Image.new("RGB", (780, 440), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    lines: list[tuple[int, str]] = [
        (30, "WELLCOME SUPERMARKET"),
        (72, "DATE: 02/12/2026"),
        (118, "APPLE FUJI              25.00"),
        (160, "FRESH MILK              32.50"),
        # Visible vertical gap before summary total
        (250, "TOTAL                   57.50"),
        (296, "VISA 4532 1234 5678 9012"),
        (340, "TEL: 9123 4567"),
    ]
    for y_pos, text in lines:
        draw.text((40, y_pos), text, fill=(0, 0, 0), font=font)

    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


def test_phase2_e2e_real_rapidocr_scan_confirm_duplicate_backup_and_offline(
    client: TestClient,
    tmp_path: Path,
) -> None:
    """Verify full Phase 2 flow using real offline RapidOcrEngine with zero disk persistence."""
    acc_resp = client.post(
        "/api/v1/accounts",
        json={
            "name": "日常現金",
            "account_type": "cash",
            "currency": "HKD",
            "initial_balance": "500.00",
            "is_default": True,
        },
    )
    assert acc_resp.status_code == 201
    account_id = acc_resp.json()["id"]

    png_bytes = _render_synthetic_wellcome_png()
    before_files = set(tmp_path.rglob("*"))
    scan_resp = client.post(
        "/api/v1/receipts/scan",
        files={"image": ("wellcome.png", png_bytes, "image/png")},
    )
    after_files = set(tmp_path.rglob("*"))

    assert scan_resp.status_code == 200
    assert before_files == after_files

    preview = scan_resp.json()
    assert preview["merchant"] == "惠康 Wellcome"
    assert preview["occurred_on"] == "2026-12-02"
    assert preview["total_amount"] == "57.50"
    assert preview["suggested_category_name"] == "日用"
    assert preview["duplicate_match"] is None
    assert preview["fingerprint"] and len(preview["fingerprint"]) == 64
    assert "4532 1234" not in preview["masked_text"]
    assert "9123 4567" not in preview["masked_text"]

    confirm_resp = client.post(
        "/api/v1/receipts/confirm",
        json={
            "account_id": account_id,
            "category_id": preview["suggested_category_id"],
            "amount": preview["total_amount"],
            "occurred_on": preview["occurred_on"],
            "note": preview["suggested_note"],
            "receipt_fingerprint": preview["fingerprint"],
        },
    )
    assert confirm_resp.status_code == 201
    created_tx = confirm_resp.json()
    assert created_tx["receipt_fingerprint"] == preview["fingerprint"]

    accounts_after = client.get("/api/v1/accounts").json()
    assert accounts_after[0]["balance"] == "442.50"

    # Re-scanning the same receipt image triggers duplicate_match warning
    dup_scan = client.post(
        "/api/v1/receipts/scan",
        files={"image": ("wellcome.png", png_bytes, "image/png")},
    )
    assert dup_scan.status_code == 200
    dup_data = dup_scan.json()
    assert dup_data["duplicate_match"] is not None
    assert dup_data["duplicate_match"]["transaction_id"] == created_tx["id"]

    # Custom merchant rule + atomic backup/restore preserve both rules and receipt fingerprint
    rule_resp = client.post(
        "/api/v1/merchant-rules",
        json={
            "keyword": "CitySuper",
            "category_id": preview["suggested_category_id"],
            "priority": 220,
        },
    )
    assert rule_resp.status_code == 201

    backup_payload = client.get("/api/v1/backup/export").json()
    clear_resp = client.post("/api/v1/demo/clear", json={"confirm": True})
    assert clear_resp.status_code == 200

    restore_resp = client.post(
        "/api/v1/backup/restore",
        json={"confirm": True, "backup": backup_payload},
    )
    assert restore_resp.status_code == 200
    assert restore_resp.json()["merchant_rules_restored"] >= 1

    rules_after = client.get("/api/v1/merchant-rules").json()
    assert any(rule["keyword"] == "CitySuper" for rule in rules_after)

    txs_after = client.get("/api/v1/transactions").json()
    assert any(tx["receipt_fingerprint"] == preview["fingerprint"] for tx in txs_after)

    # Full offline Zero-CDN sweep across all HTML routes including Phase 2 receipt scanner
    for route in (
        "/",
        "/transactions",
        "/groups",
        "/accounts",
        "/settings",
        "/receipts/scan",
        "/partials/quick-entry-modal",
    ):
        html_resp = client.get(route)
        assert html_resp.status_code == 200, f"Route failed: {route}"
        assert not EXTERNAL_URL_RE.search(html_resp.text), f"External CDN URL in {route}"
