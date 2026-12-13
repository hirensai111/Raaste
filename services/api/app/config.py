from typing import Literal

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    app_name: str = "Raaste API"
    app_env: str = "development"
    debug: bool = True
    secret_key: str = "change-me-in-production"

    host: str = "0.0.0.0"
    port: int = 8000

    database_url: str = "postgresql+psycopg2://postgres:postgres@localhost:5432/raaste"

    supabase_url: str | None = None
    supabase_key: str | None = None
    supabase_service_role_key: str | None = None
    cron_secret: str | None = None

    redis_url: str = "redis://localhost:6379/0"

    openai_api_key: str | None = None
    openai_model: str = "gpt-4o-mini"

    # A local request never falls through to a paid provider.
    ai_provider: Literal["openai", "ollama"] = "ollama"
    ollama_url: str = "http://127.0.0.1:11434"
    ollama_model: str = "gemma3:4b"
    ollama_context: int = Field(default=16384, ge=8192, le=131072)
    searxng_url: str | None = None
    research_contact: str = ""

    # Research uses a separate, web-search capable model. Never expose these
    # settings or the service role to the mobile client.
    research_model: str = "gpt-5.4-mini"
    research_admin_emails: str = ""
    research_trusted_hosts: str = ""
    research_local_db: str | None = None
    research_auto_refresh: bool = True
    research_daily_limit: int = 6
    planning_daily_limit: int = 24
    google_maps_api_key: str | None = None
    research_check_places: bool = False

    cors_origins: list[str] = ["*"]

    @property
    def is_production(self) -> bool:
        return self.app_env.lower() == "production"


settings = Settings()
