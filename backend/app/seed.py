"""Creates the default plan and the two default accounts if they don't exist.

Passwords come only from settings (backend/.env). With no password set, that
account is not created — nothing secret ever lives in the repository.
"""

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.db import utcnow
from app.models import UsagePlan, User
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
    session.commit()
