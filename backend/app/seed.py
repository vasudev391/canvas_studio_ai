"""Creates the default plan and the two default accounts if they don't exist.

Passwords come only from settings (backend/.env). With no password set, that
account is not created — nothing secret ever lives in the repository.
"""

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.db import utcnow
from app.models import LlmProviderRow, UsagePlan, User
from app.services.secrets import encrypt
from app.services.security import hash_password, normalize_email


def run(session: Session, settings: Settings) -> None:
    if session.scalar(select(UsagePlan).where(UsagePlan.is_default.is_(True))) is None:
        session.add(UsagePlan(name="Default", monthly_generations=100, daily_generations=20, max_upload_mb=25, is_default=True))

    accounts = [
        (settings.default_admin_email, settings.default_admin_password, "super_admin", "John Deo"),
        (settings.default_user_email, settings.default_user_password, "user", "Cat Deo"),
    ]
    for email, password, role, name in accounts:
        if not email or not password:
            continue
        email = normalize_email(email)
        if session.scalar(select(User).where(User.email == email)) is not None:
            continue
        session.add(
            User(
                email=email,
                name=name,
                password_hash=hash_password(password),
                role=role,
                status="active",
                must_change_password=True,
                approved_at=utcnow(),
            )
        )
    _env_model(session, settings)
    session.commit()


def _env_model(session: Session, settings: Settings) -> None:
    """The model from backend/.env, kept in step with it on every start."""
    if not settings.llm_api_url:
        return
    rows = session.scalars(select(LlmProviderRow)).all()
    p = next((r for r in rows if (r.settings_json or {}).get("source") == "env"), None)
    if p is None:
        p = LlmProviderRow(name="", kind="", base_url="", model="", settings_json={}, is_active=not any(r.is_active for r in rows))
        session.add(p)
    p.name = settings.llm_display_name or "Qwen on NJ server"
    p.kind = settings.llm_provider or "vllm"
    p.base_url = settings.llm_api_url.rstrip("/")
    p.model = settings.llm_model
    p.settings_json = {**(p.settings_json or {}), "source": "env", "vision": settings.llm_reads_images}
    if settings.llm_api_key:
        p.api_key_encrypted = encrypt(settings.llm_api_key, settings.key_encryption_key or settings.jwt_secret)
