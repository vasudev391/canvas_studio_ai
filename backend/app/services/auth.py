import secrets
from datetime import datetime, timedelta
from functools import lru_cache

import jwt
from fastapi import HTTPException
from sqlalchemy import or_, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.config import Settings
from app.db import as_utc, utcnow
from app.models import LoginEvent, RefreshToken, User
from app.services.security import check_password_rule, hash_password, new_token, normalize_email, sha256, verify_password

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


def new_account(session: Session, *, name: str, email: str, password: str, domains: list | None = None, **fields) -> User:
    """Adds an account, or says what is wrong with it. The caller commits."""
    name, email = name.strip(), normalize_email(email)
    if not name:
        raise HTTPException(422, "Enter a name.")
    if "@" not in email or "." not in email.rsplit("@", 1)[-1]:
        raise HTTPException(422, "Enter a valid email address.")
    if domains and email.rsplit("@", 1)[-1] not in domains:
        raise HTTPException(422, f"Use your work email ({', '.join(domains)}).")
    if (msg := check_password_rule(password)) is not None:
        raise HTTPException(422, msg)
    taken = HTTPException(409, "An account with this email already exists.")
    if session.scalar(select(User).where(User.email == email)) is not None:
        raise taken
    user = User(email=email, name=name, password_hash=hash_password(password), **fields)
    session.add(user)
    try:
        session.flush()
    except IntegrityError:  # someone added the same email a moment ago
        session.rollback()
        raise taken
    return user


def access_token(user: User, settings: Settings, ends: datetime) -> str:
    """Short-lived, and never longer than the sign-in itself."""
    now = utcnow()
    claims = {"sub": user.id, "role": user.role, "type": "access", "iat": now, "exp": min(now + timedelta(minutes=settings.access_minutes), ends)}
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


def issue_refresh(session: Session, user: User, settings: Settings, ip: str = "", agent: str = "", ends: datetime | None = None) -> tuple[str, datetime]:
    """[ends]: when the sign-in that is being refreshed ends. None = a new sign-in."""
    raw = new_token()
    limit = utcnow() + timedelta(minutes=settings.session_minutes)
    ends = min(ends, limit) if ends else limit
    session.add(
        RefreshToken(
            user_id=user.id,
            token_hash=sha256(raw),
            expires_at=ends,
            ip=ip[:64],
            user_agent=agent[:255],
        )
    )
    return raw, ends


def revoke_all(session: Session, user_id: str) -> None:
    session.execute(
        update(RefreshToken).where(RefreshToken.user_id == user_id, RefreshToken.revoked_at.is_(None)).values(revoked_at=utcnow())
    )


def status_error(user: User) -> HTTPException | None:
    if user.deleted_at is not None:
        return HTTPException(403, STATUS_MESSAGES["disabled"])
    msg = STATUS_MESSAGES.get(user.status)
    return HTTPException(403, msg) if msg else None


@lru_cache
def _nobodys_hash() -> str:
    return hash_password(secrets.token_hex(16))


def login(session: Session, settings: Settings, email: str, password: str, as_admin: bool, ip: str = "", agent: str = "") -> tuple[User, str, str, datetime]:
    email = normalize_email(email)
    user = session.scalar(select(User).where(User.email == email))
    now = utcnow()

    def fail(reason: str, exc: HTTPException):
        session.add(LoginEvent(user_id=user.id if user else None, email_tried=email[:254], success=False, reason=reason, ip=ip[:64], user_agent=agent[:255]))
        session.commit()
        raise exc

    if user is None:
        verify_password(password, _nobodys_hash())  # as slow as a real one, or the time tells who has an account
        fail("unknown email", HTTPException(401, WRONG))
    locked = as_utc(user.locked_until)
    if locked and locked > now:
        fail("locked", HTTPException(403, LOCKED))
    # Counted before the password is checked, in one step of the database: tries
    # sent side by side each get their own number.
    tries = session.scalar(
        update(User)
        .where(User.id == user.id, or_(User.locked_until.is_(None), User.locked_until <= now))
        .values(failed_logins=User.failed_logins + 1)
        .returning(User.failed_logins),
        execution_options={"synchronize_session": False},
    )
    session.commit()  # checking a password is slow; let the others in
    if tries is None or tries > LOCK_AFTER:
        fail("locked", HTTPException(403, LOCKED))
    if not verify_password(password, user.password_hash):
        if tries >= LOCK_AFTER:
            session.execute(update(User).where(User.id == user.id).values(failed_logins=0, locked_until=now + timedelta(minutes=LOCK_MINUTES)))
        fail("wrong password", HTTPException(401, WRONG))
    session.refresh(user)
    user.failed_logins = 0
    user.locked_until = None
    if (err := status_error(user)) is not None:
        fail(f"status {user.status}", err)
    if as_admin and user.role not in ADMIN_ROLES:
        fail("not admin", HTTPException(403, NOT_ADMIN))

    user.last_login_at = now
    user.last_active_at = now
    refresh, ends = issue_refresh(session, user, settings, ip, agent)
    session.add(LoginEvent(user_id=user.id, email_tried=email, success=True, reason="admin" if as_admin else "user", ip=ip[:64], user_agent=agent[:255]))
    session.commit()
    return user, access_token(user, settings, ends), refresh, ends


def refresh(session: Session, settings: Settings, raw: str) -> tuple[User, str, str, datetime]:
    row = session.scalar(select(RefreshToken).where(RefreshToken.token_hash == sha256(raw)))
    expired = HTTPException(401, "Your session has expired. Please sign in again.")
    if row is None or row.revoked_at is not None or as_utc(row.expires_at) <= utcnow():
        raise expired
    user = session.get(User, row.user_id)
    if user is None or status_error(user) is not None:
        raise expired
    row.revoked_at = utcnow()  # rotate
    new_raw, ends = issue_refresh(session, user, settings, row.ip, row.user_agent, as_utc(row.expires_at))
    session.commit()
    return user, access_token(user, settings, ends), new_raw, ends


def logout(session: Session, raw: str) -> None:
    row = session.scalar(select(RefreshToken).where(RefreshToken.token_hash == sha256(raw)))
    if row is not None and row.revoked_at is None:
        row.revoked_at = utcnow()
        session.commit()
