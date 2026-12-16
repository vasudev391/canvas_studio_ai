from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.deps import ACCESS_COOKIE, REFRESH_COOKIE, client_ip, current_user, get_session, get_settings
from app.models import EmailOutbox, User
from app.schemas.auth import ChangePasswordIn, LoginIn, RefreshIn, SignupIn, TokensOut, UserOut
from app.services import app_settings, audit, auth
from app.services.security import check_password_rule, hash_password, normalize_email, verify_password

router = APIRouter(prefix="/api/auth", tags=["auth"])


def _tokens(user: User, access: str, refresh: str) -> TokensOut:
    return TokensOut(access=access, refresh=refresh, user=UserOut.model_validate(user))


def _set_cookies(response: Response, settings: Settings, access: str, refresh: str) -> None:
    """httpOnly session cookies for the web app: scripts on the page can never read them."""
    common = {"httponly": True, "secure": settings.cookie_secure, "samesite": "lax"}
    response.set_cookie(ACCESS_COOKIE, access, max_age=settings.access_minutes * 60, path="/api", **common)
    response.set_cookie(REFRESH_COOKIE, refresh, max_age=settings.refresh_days * 86400, path="/api/auth", **common)


def _clear_cookies(response: Response) -> None:
    response.delete_cookie(ACCESS_COOKIE, path="/api")
    response.delete_cookie(REFRESH_COOKIE, path="/api/auth")


def _refresh_value(body: RefreshIn | None, request: Request) -> str:
    return (body.refresh if body else "") or request.cookies.get(REFRESH_COOKIE, "")


@router.post("/login", response_model=TokensOut)
def login(
    body: LoginIn, request: Request, response: Response, session: Session = Depends(get_session), settings: Settings = Depends(get_settings)
):
    user, access, refresh = auth.login(
        session, settings, body.email, body.password, body.as_admin, client_ip(request), request.headers.get("user-agent", "")
    )
    if body.set_cookie:
        _set_cookies(response, settings, access, refresh)
    return _tokens(user, access, refresh)


@router.post("/refresh", response_model=TokensOut)
def refresh(
    request: Request, response: Response, body: RefreshIn | None = None, session: Session = Depends(get_session), settings: Settings = Depends(get_settings)
):
    raw = _refresh_value(body, request)
    if not raw:
        raise HTTPException(401, "Your session has expired. Please sign in again.")
    user, access, new_refresh = auth.refresh(session, settings, raw)
    if REFRESH_COOKIE in request.cookies:
        _set_cookies(response, settings, access, new_refresh)
    return _tokens(user, access, new_refresh)


@router.post("/logout", status_code=204)
def logout(request: Request, body: RefreshIn | None = None, session: Session = Depends(get_session)):
    raw = _refresh_value(body, request)
    if raw:
        auth.logout(session, raw)
    response = Response(status_code=204)
    _clear_cookies(response)
    return response


@router.post("/change-password", response_model=TokensOut)
def change_password(
    body: ChangePasswordIn,
    request: Request,
    response: Response,
    user: User = Depends(current_user),
    session: Session = Depends(get_session),
    settings: Settings = Depends(get_settings),
):
    # 422, not 401: a client reads 401 as "your session expired".
    if not verify_password(body.current, user.password_hash):
        raise HTTPException(422, "Your current password is wrong.")
    if (msg := check_password_rule(body.new)) is not None:
        raise HTTPException(422, msg)
    user.password_hash = hash_password(body.new)
    user.must_change_password = False
    auth.revoke_all(session, user.id)  # signs out every other session
    refresh = auth.issue_refresh(session, user, settings, client_ip(request), request.headers.get("user-agent", ""))
    session.commit()
    access = auth.access_token(user, settings)
    if ACCESS_COOKIE in request.cookies:
        _set_cookies(response, settings, access, refresh)
    return _tokens(user, access, refresh)


@router.post("/signup", status_code=202)
def signup(body: SignupIn, request: Request, session: Session = Depends(get_session)):
    if not app_settings.get(session, "signup_open"):
        raise HTTPException(403, "Sign-up is closed. Ask an admin for an account.")
    email = normalize_email(body.email)
    if "@" not in email or "." not in email.rsplit("@", 1)[-1]:
        raise HTTPException(422, "Enter a valid email address.")
    domains = app_settings.get(session, "allowed_domains") or []
    if domains and email.rsplit("@", 1)[-1] not in domains:
        raise HTTPException(422, f"Use your work email ({', '.join(domains)}).")
    if (msg := check_password_rule(body.password)) is not None:
        raise HTTPException(422, msg)
    if session.scalar(select(User).where(User.email == email)) is not None:
        raise HTTPException(409, "An account with this email already exists.")
    user = User(email=email, name=body.name.strip(), password_hash=hash_password(body.password), status="pending", role="user",
                department=body.department.strip(), reason=body.reason.strip())
    session.add(user)
    for admin in session.scalars(select(User).where(User.role.in_(auth.ADMIN_ROLES), User.status == "active")):
        session.add(EmailOutbox(to_email=admin.email, template="signup_pending", payload_json={"name": user.name, "email": email, "reason": user.reason}))
    session.flush()
    audit.log(session, None, "user.signup", "user", user.id, after={"email": email}, ip=client_ip(request))
    session.commit()
    return {"detail": "Thanks. An admin will review your request and email you."}
