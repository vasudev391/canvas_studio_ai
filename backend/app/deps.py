from collections.abc import Iterator
from datetime import timedelta

from fastapi import Depends, HTTPException, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session

from app.config import Settings
from app.db import as_utc, utcnow
from app.models import User
from app.services.auth import ADMIN_ROLES, decode_access, status_error

_bearer = HTTPBearer(auto_error=False)


def get_settings(request: Request) -> Settings:
    return request.app.state.settings


def get_session(request: Request) -> Iterator[Session]:
    session = request.app.state.sessionmaker()
    try:
        yield session
    finally:
        session.close()


def client_ip(request: Request) -> str:
    return request.client.host if request.client else ""


def current_user(
    request: Request,
    creds: HTTPAuthorizationCredentials | None = Depends(_bearer),
    session: Session = Depends(get_session),
    settings: Settings = Depends(get_settings),
) -> User:
    if creds is None:
        raise HTTPException(401, "Please sign in.")
    user = session.get(User, decode_access(creds.credentials, settings))
    if user is None:
        raise HTTPException(401, "Please sign in.")
    request.state.user_id = user.id  # so an error report can say who was affected
    if (err := status_error(user)) is not None:
        raise err
    now = utcnow()
    last = as_utc(user.last_active_at)
    if last is None or now - last > timedelta(minutes=1):
        user.last_active_at = now
        session.commit()
    return user


def require_admin(user: User = Depends(current_user)) -> User:
    if user.role not in ADMIN_ROLES:
        raise HTTPException(403, "Only admins can do this.")
    return user


def require_super_admin(user: User = Depends(current_user)) -> User:
    if user.role != "super_admin":
        raise HTTPException(403, "Only a super admin can do this.")
    return user
