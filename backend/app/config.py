from functools import lru_cache

from pydantic import field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Every setting comes from the environment or backend/.env (never committed)."""

    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    database_url: str = "sqlite:///./studio.db"
    jwt_secret: str = ""
    key_encryption_key: str = ""  # Fernet key for model-server API keys; derived from jwt_secret if empty
    access_minutes: int = 15
    session_minutes: int = 30 * 24 * 60  # a sign-in ends when nobody used it for this long

    default_admin_email: str = "johndeo@gmail.com"
    default_admin_password: str = ""
    default_user_email: str = "catdeo@gmail.com"
    default_user_password: str = ""

    # The AI model everyone starts with. When llm_api_url is set it is created
    # (or updated) on every start and made active; admins can add more.
    llm_display_name: str = "Qwen on NJ server"
    llm_provider: str = "vllm"  # vllm | ollama | lmStudio | llamaCpp | openAiCompatible | gemini | claude | openAiCloud
    llm_api_url: str = ""
    llm_model: str = ""
    llm_api_key: str = ""
    llm_reads_images: bool = True

    smtp_host: str = ""
    smtp_port: int = 587
    smtp_user: str = ""
    smtp_password: str = ""
    smtp_from: str = ""
    app_url: str = "http://localhost:8080"

    cors_origins: list[str] = ["http://localhost:8080"]
    timezone: str = "Asia/Kolkata"
    storage_dir: str = "storage"
    log_file: str = ""  # warnings and errors are also written here
    web_dir: str = ""  # a Flutter web build to serve at /, so app and API share one address

    @field_validator("database_url")
    @classmethod
    def _psycopg(cls, url: str) -> str:
        """Accept the usual postgresql:// form; the installed driver is psycopg 3."""
        for prefix in ("postgresql://", "postgres://"):
            if url.startswith(prefix):
                return "postgresql+psycopg://" + url.removeprefix(prefix)
        return url


@lru_cache
def get_settings() -> Settings:
    return Settings()
