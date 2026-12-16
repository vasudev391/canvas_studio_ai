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


ACCESS_COOKIE = "nj_access"
REFRESH_COOKIE = "nj_refresh"
CSRF_HEADER = "X-NJ-CSRF"
_SAFE_METHODS = {"GET", "HEAD", "OPTIONS"}


def _access_token(request: Request, creds: HTTPAuthorizationCredentials | None) -> str:
    """A bearer header (Flutter app) wins; otherwise the web app's httpOnly cookie.
    Cookie sign-in on a state-changing request also needs the CSRF header, which a
    page on another site cannot send without a CORS preflight this API refuses."""
    if creds is not None:
        return creds.credentials
    token = request.cookies.get(ACCESS_COOKIE)
    if not token:
        raise HTTPException(401, "Please sign in.")
    if request.method not in _SAFE_METHODS and request.headers.get(CSRF_HEADER) != "1":
        raise HTTPException(403, "Missing CSRF header.")
    return token


def current_user(
    request: Request,
    creds: HTTPAuthorizationCredentials | None = Depends(_bearer),
    session: Session = Depends(get_session),
    settings: Settings = Depends(get_settings),
) -> User:
    user = session.get(User, decode_access(_access_token(request, creds), settings))
    if user is None:
        raise HTTPException(401, "Please sign in.")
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
