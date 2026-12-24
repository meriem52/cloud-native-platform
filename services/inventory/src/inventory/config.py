"""12-factor configuration loaded from environment variables."""

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="INVENTORY_", extra="ignore")

    port: int = 8080
    log_level: str = "info"
    seed_demo_data: bool = True
    nats_url: str | None = None
    version: str = "dev"
