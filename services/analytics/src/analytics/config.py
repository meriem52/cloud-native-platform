"""12-factor configuration loaded from environment variables."""

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="ANALYTICS_", extra="ignore")

    port: int = 8080
    log_level: str = "info"
    nats_url: str | None = None
    stream_name: str = "ORDERS"
    # ":memory:" by default: the projection is rebuilt from the stream at start-up (ADR 0027).
    database: str = ":memory:"
    # DuckDB memory cap, kept below the container limit.
    memory_limit: str = "256MB"
    threads: int = 2
    # Spill directory for queries larger than memory_limit (the root filesystem is read-only).
    temp_directory: str = "/tmp/duckdb"  # noqa: S108 - an emptyDir in Kubernetes
    version: str = "dev"
    # Demo orders for a local run without NATS (the web UI then has something to show).
    seed_demo_data: bool = False
