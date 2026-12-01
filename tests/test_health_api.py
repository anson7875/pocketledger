"""Integration tests for health, OpenAPI docs, and Alembic migrations."""

from fastapi.testclient import TestClient
from sqlalchemy import create_engine, inspect


def test_health_endpoint_returns_ok(client: TestClient) -> None:
    response = client.get("/api/v1/health")
    assert response.status_code == 200
    assert response.json() == {
        "status": "ok",
        "database": "ok",
        "version": "0.1.0",
        "default_currency": "HKD",
    }


def test_openapi_and_docs_are_available(client: TestClient) -> None:
    openapi_resp = client.get("/openapi.json")
    assert openapi_resp.status_code == 200
    paths = openapi_resp.json()["paths"]
    assert "/api/v1/health" in paths

    docs_resp = client.get("/docs")
    assert docs_resp.status_code == 200


def test_alembic_migration_creates_app_settings_table(test_db_url: str) -> None:
    engine = create_engine(test_db_url)
    try:
        tables = inspect(engine).get_table_names()
        assert "app_settings" in tables
        assert "alembic_version" in tables
    finally:
        engine.dispose()
