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

    # The AI model everyone starts with. When llm_api_url is set it is created
    # (or updated) on every start and made active; admins can add more.
    llm_display_name: str = "Qwen on NJ server"
    llm_provider: str = "vllm"  # vllm | ollama | lmStudio | llamaCpp | openAiCompatible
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
    # Session cookies for the web app (login with set_cookie). Secure needs HTTPS; turn off only for local http.
    cookie_secure: bool = True


@lru_cache
def get_settings() -> Settings:
    return Settings()
