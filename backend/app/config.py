from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Every setting comes from the environment or backend/.env (never committed)."""

    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    database_url: str = "sqlite:///./studio.db"
    jwt_secret: str = ""
    key_encryption_key: str = ""  # Fernet key for model-server API keys; derived from jwt_secret if empty
    access_minutes: int = 15
    refresh_days: int = 7

    default_admin_email: str = "johndeo@gmail.com"
    default_admin_password: str = ""
    default_user_email: str = "catdeo@gmail.com"
    default_user_password: str = ""

    smtp_host: str = ""
    smtp_port: int = 587
    smtp_user: str = ""
    smtp_password: str = ""
    smtp_from: str = ""
    app_url: str = "http://localhost:8080"

    cors_origins: list[str] = ["http://localhost:8080"]
    timezone: str = "Asia/Kolkata"
    storage_dir: str = "storage"


@lru_cache
def get_settings() -> Settings:
    return Settings()
