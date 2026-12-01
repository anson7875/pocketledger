"""Programmatic Alembic migration runner."""

from pathlib import Path

from alembic import command
from alembic.config import Config

from pocketledger.db.session import ensure_sqlite_parent_dir


def _find_alembic_ini() -> Path:
    """Locate alembic.ini by walking up from this module's directory."""
    for parent in Path(__file__).resolve().parents:
        candidate = parent / "alembic.ini"
        if candidate.is_file():
            return candidate
    raise FileNotFoundError("Could not locate alembic.ini in parent directories.")


def run_migrations(database_url: str) -> None:
    """Run Alembic migrations up to head for the specified database URL."""
    alembic_ini = _find_alembic_ini()
    ensure_sqlite_parent_dir(database_url)
    alembic_cfg = Config(str(alembic_ini))
    alembic_cfg.set_main_option("script_location", str(alembic_ini.parent / "alembic"))
    alembic_cfg.set_main_option("sqlalchemy.url", database_url)
    command.upgrade(alembic_cfg, "head")
