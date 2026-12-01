"""Integration tests for the local-first Zero-CDN Mobile-first PWA shell."""

import re

import pytest
from fastapi.testclient import TestClient

EXTERNAL_URL_RE = re.compile(r"""(?:src|href)\s*=\s*["']https?://""", re.IGNORECASE)


@pytest.mark.parametrize(
    ("path", "expected_title"),
    [
        ("/", "本月總覽"),
        ("/transactions", "交易紀錄"),
        ("/groups", "分帳群組"),
        ("/accounts", "帳戶"),
        ("/settings", "設定"),
    ],
)
def test_pwa_shell_pages_render_zero_cdn_assets(
    client: TestClient,
    path: str,
    expected_title: str,
) -> None:
    response = client.get(path)
    assert response.status_code == 200
    html = response.text

    assert expected_title in html
    header_match = re.search(r"<header\b[^>]*>.*?</header>", html, re.DOTALL)
    assert header_match is not None
    header_html = header_match.group(0)
    assert expected_title in header_html
    assert "/static/icons/icon.svg" in header_html
    assert "PocketLedger" not in header_html
    assert "總覽" in html
    assert "交易" in html
    assert "分帳" in html
    assert "帳戶" in html
    assert 'href="/manifest.json"' in html
    assert 'href="/static/css/app.css"' in html
    assert 'src="/static/js/htmx.min.js"' in html
    assert EXTERNAL_URL_RE.search(html) is None


def test_quick_entry_modal_partial_renders(client: TestClient) -> None:
    response = client.get("/partials/quick-entry-modal")
    assert response.status_code == 200
    assert "快速輸入" in response.text
    assert "表單輸入" in response.text


def test_pwa_manifest_and_static_assets_served_locally(client: TestClient) -> None:
    manifest = client.get("/manifest.json")
    assert manifest.status_code == 200
    payload = manifest.json()
    assert payload["name"] == "PocketLedger"
    assert payload["display"] == "standalone"

    for asset in ("/static/css/app.css", "/static/js/htmx.min.js", "/static/icons/icon.svg"):
        asset_resp = client.get(asset)
        assert asset_resp.status_code == 200
        assert len(asset_resp.content) > 0
