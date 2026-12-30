"""Creates the default plan and the two default accounts if they don't exist.

Passwords come only from settings (backend/.env). With no password set, that
account is not created — nothing secret ever lives in the repository.
"""

import hmac

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.db import utcnow
from app.models import LlmProviderRow, UsagePlan, User
from app.services import app_settings, outside
from app.services.recover import unfinished_answers
from app.services.secrets import decrypt, encrypt
from app.services.security import hash_password, normalize_email

ENV_MODEL = "env_model"  # app_settings: the env file's model as last applied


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
    unfinished_answers(session)
    session.commit()


def _key_mark(key: str, secret: str) -> str:
    """Tells whether a key changed, without storing the key a second time."""
    return hmac.new(secret.encode(), key.encode(), "sha256").hexdigest() if key else ""


_SERVER = ("kind", "base_url", "model", "key")  # belong together: a mix of two servers works with neither


def _env_model(session: Session, settings: Settings) -> None:
    """The model from the env file. What was changed or deleted in the app wins;
    the rest follows the file. Only a change of the file itself counts, so the
    values applied last time are remembered."""
    away = settings.llm_provider in outside.SERVICES
    if not settings.llm_api_url and not (away and settings.llm_model):
        return
    secret = settings.key_encryption_key or settings.jwt_secret
    new = {
        "name": settings.llm_display_name or "Qwen on NJ server",
        "kind": settings.llm_provider or "vllm",
        "base_url": outside.shown_url(settings.llm_provider) if away else settings.llm_api_url.rstrip("/"),
        "model": settings.llm_model,
        "key": _key_mark(settings.llm_api_key, secret),
        "vision": settings.llm_reads_images,
    }
    last = app_settings.get(session, ENV_MODEL)
    rows = session.scalars(select(LlmProviderRow)).all()
    p = next((r for r in rows if (r.settings_json or {}).get("source") == "env"), None)
    if p is None:
        if last == new:
            return  # deleted in the app
        p = LlmProviderRow(name="", kind="", base_url="", model="", settings_json={"source": "env", **(outside.ROOMY if away else {})}, is_active=not away and not any(r.is_active for r in rows))
        session.add(p)
        follow = set(new)
    else:
        now = {"name": p.name, "kind": p.kind, "base_url": p.base_url, "model": p.model, "key": _key_mark(decrypt(p.api_key_encrypted, secret), secret), "vision": (p.settings_json or {}).get("vision")}
        # No record yet: saved by an earlier version, and nobody knows who wrote it. Keep it.
        follow = {f for f in new if last is not None and now[f] == last.get(f)}
        if not follow.issuperset(_SERVER):
            follow -= set(_SERVER)
    for f in follow & {"name", "kind", "base_url", "model"}:
        setattr(p, f, new[f])
    if "vision" in follow:
        p.settings_json = {**(p.settings_json or {}), "vision": new["vision"]}
    if "key" in follow and new["key"] != (last or {}).get("key", ""):
        p.api_key_encrypted = encrypt(settings.llm_api_key, secret)
    if last != new:
        app_settings.put(session, ENV_MODEL, new, None)
