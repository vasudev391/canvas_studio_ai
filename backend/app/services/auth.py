from datetime import timedelta

import jwt
from fastapi import HTTPException
from sqlalchemy import select, update
from sqlalchemy.orm import Session

from app.config import Settings
from app.db import as_utc, utcnow
from app.models import LoginEvent, RefreshToken, User
from app.services.security import new_token, normalize_email, sha256, verify_password

ADMIN_ROLES = ("admin", "super_admin")
LOCK_AFTER = 5
LOCK_MINUTES = 15

WRONG = "Wrong email or password."
LOCKED = "Account locked. Try again in 15 minutes."
NOT_ADMIN = "This account isn't an admin."
STATUS_MESSAGES = {
    "pending": "Your account is waiting for admin approval.",
    "disabled": "This account is disabled. Ask an admin.",
    "rejected": "Your request for access was not approved.",
}


def access_token(user: User, settings: Settings) -> str:
    now = utcnow()
    claims = {"sub": user.id, "role": user.role, "type": "access", "iat": now, "exp": now + timedelta(minutes=settings.access_minutes)}
    return jwt.encode(claims, settings.jwt_secret, algorithm="HS256")


def decode_access(token: str, settings: Settings) -> str:
    """Returns the user id, or raises 401."""
    try:
        claims = jwt.decode(token, settings.jwt_secret, algorithms=["HS256"])
    except jwt.PyJWTError:
        raise HTTPException(401, "Your session has expired. Please sign in again.")
    if claims.get("type") != "access":
        raise HTTPException(401, "Please sign in.")
    return claims["sub"]


def issue_refresh(session: Session, user: User, settings: Settings, ip: str = "", agent: str = "") -> str:
    raw = new_token()
    session.add(
        RefreshToken(
            user_id=user.id,
            token_hash=sha256(raw),
            expires_at=utcnow() + timedelta(days=settings.refresh_days),
            ip=ip[:64],
            user_agent=agent[:255],
        )
    )
    return raw


def revoke_all(session: Session, user_id: str) -> None:
    session.execute(
        update(RefreshToken).where(RefreshToken.user_id == user_id, RefreshToken.revoked_at.is_(None)).values(revoked_at=utcnow())
    )


def status_error(user: User) -> HTTPException | None:
    if user.deleted_at is not None:
        return HTTPException(403, STATUS_MESSAGES["disabled"])
    msg = STATUS_MESSAGES.get(user.status)
    return HTTPException(403, msg) if msg else None


def login(session: Session, settings: Settings, email: str, password: str, as_admin: bool, ip: str = "", agent: str = "") -> tuple[User, str, str]:
    email = normalize_email(email)
    user = session.scalar(select(User).where(User.email == email))
    now = utcnow()

    def fail(reason: str, exc: HTTPException):
        session.add(LoginEvent(user_id=user.id if user else None, email_tried=email[:254], success=False, reason=reason, ip=ip[:64], user_agent=agent[:255]))
        session.commit()
        raise exc

    if user is None:
        fail("unknown email", HTTPException(401, WRONG))
    locked = as_utc(user.locked_until)
    if locked and locked > now:
        fail("locked", HTTPException(403, LOCKED))
    if not verify_password(password, user.password_hash):
        user.failed_logins += 1
        if user.failed_logins >= LOCK_AFTER:
            user.failed_logins = 0
            user.locked_until = now + timedelta(minutes=LOCK_MINUTES)
        fail("wrong password", HTTPException(401, WRONG))
    user.failed_logins = 0
    user.locked_until = None
    if (err := status_error(user)) is not None:
        fail(f"status {user.status}", err)
    if as_admin and user.role not in ADMIN_ROLES:
        fail("not admin", HTTPException(403, NOT_ADMIN))

    user.last_login_at = now
    user.last_active_at = now
    refresh = issue_refresh(session, user, settings, ip, agent)
    session.add(LoginEvent(user_id=user.id, email_tried=email, success=True, reason="admin" if as_admin else "user", ip=ip[:64], user_agent=agent[:255]))
    session.commit()
    return user, access_token(user, settings), refresh


def refresh(session: Session, settings: Settings, raw: str) -> tuple[User, str, str]:
    row = session.scalar(select(RefreshToken).where(RefreshToken.token_hash == sha256(raw)))
    expired = HTTPException(401, "Your session has expired. Please sign in again.")
    if row is None or row.revoked_at is not None or as_utc(row.expires_at) <= utcnow():
        raise expired
    user = session.get(User, row.user_id)
    if user is None or status_error(user) is not None:
        raise expired
    row.revoked_at = utcnow()  # rotate
    new_raw = issue_refresh(session, user, settings, row.ip, row.user_agent)
    session.commit()
    return user, access_token(user, settings), new_raw


def logout(session: Session, raw: str) -> None:
    row = session.scalar(select(RefreshToken).where(RefreshToken.token_hash == sha256(raw)))
    if row is not None and row.revoked_at is None:
        row.revoked_at = utcnow()
        session.commit()
