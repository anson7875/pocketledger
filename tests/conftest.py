"""Shared pytest fixtures for isolated database integration tests."""

from collections.abc import Iterator
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from pocketledger.config import Settings
from pocketledger.db.migrations import run_migrations
from pocketledger.main import create_app


@pytest.fixture
def test_db_url(tmp_path: Path) -> str:
    """Create and migrate an isolated SQLite database for a single test."""
    db_file = tmp_path / "test_pocketledger.db"
    db_url = f"sqlite:///{db_file.as_posix()}"
    run_migrations(db_url)
    return db_url


@pytest.fixture
def client(test_db_url: str) -> Iterator[TestClient]:
    """Provide a FastAPI TestClient wired to the isolated test database."""
    settings = Settings(database_url=test_db_url, app_env="test")
    app = create_app(settings=settings)
    with TestClient(app) as test_client:
        yield test_client
