"""Application configuration loaded from environment variables."""

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Runtime settings for PocketLedger."""

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    app_name: str = "PocketLedger"
    app_version: str = "0.1.0"
    app_env: str = "development"
    default_currency: str = "HKD"
    database_url: str = "sqlite:///./data/pocketledger.db"
