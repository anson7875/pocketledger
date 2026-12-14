"""Tests for Phase 4.1 inline Alipay-style Privacy Hide Amounts mode in Python PWA."""

import re
from decimal import Decimal

from fastapi.testclient import TestClient
from markupsafe import Markup

from pocketledger.web.formatting import PRIVACY_MASK_TEXT, format_money_html

EXTERNAL_URL_RE = re.compile(r"""(?:src|href)\s*=\s*["']https?://""", re.IGNORECASE)


def test_format_money_html_wraps_value_and_mask() -> None:
    rendered = format_money_html(Decimal("1234.50"), "HKD")
    assert isinstance(rendered, Markup)
    html = str(rendered)
    assert '<span class="pl-money">' in html
    assert '<span class="pl-money-val">HK$ 1,234.50</span>' in html
    assert f'<span class="pl-money-mask" aria-hidden="true">{PRIVACY_MASK_TEXT}</span>' in html


def test_format_money_html_includes_prefix_inside_masked_value_and_escapes() -> None:
    rendered = format_money_html(Decimal("500"), "JPY", prefix="+")
    assert '<span class="pl-money-val">+JPY 500.00</span>' in str(rendered)

    escaped = format_money_html(Decimal("10"), "HKD", prefix="<tag>")
    assert "&lt;tag&gt;HK$ 10.00" in str(escaped)
    assert "<tag>" not in str(escaped)


def test_summary_pages_include_inline_eye_toggle_and_summary_masking(client: TestClient) -> None:
    demo_resp = client.post("/api/v1/demo/reset", json={"confirm": True})
    assert demo_resp.status_code == 200

    for path in ("/", "/accounts", "/analytics"):
        resp = client.get(path)
        assert resp.status_code == 200
        html = resp.text
        assert 'data-privacy-toggle="true"' in html
        assert "pocketledger-privacy-mask" in html
        assert "pocketledger-privacy-on-launch" in html
        assert 'class="pl-money"' in html
        assert f'class="pl-money-mask" aria-hidden="true">{PRIVACY_MASK_TEXT}</span>' in html
        # Eye button should live inline next to totals, not in the top <header>.
        header_match = re.search(r"<header\b[^>]*>.*?</header>", html, re.DOTALL)
        assert header_match is not None
        assert 'data-privacy-toggle="true"' not in header_match.group(0)
        assert "PocketLedger" not in html
        assert EXTERNAL_URL_RE.search(html) is None


def test_detail_pages_keep_individual_items_unmasked(client: TestClient) -> None:
    demo_resp = client.post("/api/v1/demo/reset", json={"confirm": True})
    assert demo_resp.status_code == 200

    for path in ("/transactions", "/groups", "/fx-calculator"):
        resp = client.get(path)
        assert resp.status_code == 200
        assert 'class="pl-money"' not in resp.text
        assert "PocketLedger" not in resp.text
        assert EXTERNAL_URL_RE.search(resp.text) is None


def test_settings_page_renders_privacy_controls(client: TestClient) -> None:
    resp = client.get("/settings")
    assert resp.status_code == 200
    html = resp.text
    assert 'id="privacy-settings-panel"' in html
    assert "隱私顯示" in html
    assert "隱藏總餘額與總收支" in html
    assert 'id="privacy-mask-settings-toggle"' in html
    assert 'id="privacy-hide-on-launch-toggle"' in html
    assert "window.setPrivacyMask(this.checked)" in html
    assert "window.setPrivacyHideOnLaunch(this.checked)" in html
    assert "PocketLedger" not in html
    assert EXTERNAL_URL_RE.search(html) is None


def test_quick_entry_and_receipt_scan_keep_active_inputs_unmasked(client: TestClient) -> None:
    qe_resp = client.get("/partials/quick-entry-modal")
    assert qe_resp.status_code == 200
    assert 'class="pl-money"' not in qe_resp.text

    receipt_resp = client.get("/receipts/scan")
    assert receipt_resp.status_code == 200
    assert 'class="pl-money"' not in receipt_resp.text
    assert "PocketLedger" not in receipt_resp.text
