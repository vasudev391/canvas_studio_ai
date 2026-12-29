from datetime import datetime

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.db import utcnow
from app.deps import client_ip, current_user, get_session, get_settings
from app.models import EmailOutbox, User
from app.schemas.auth import ChangePasswordIn, LoginIn, RefreshIn, SignupIn, TokensOut, UserOut
from app.services import app_settings, audit, auth
from app.services.security import check_password_rule, hash_password, normalize_email, verify_password

router = APIRouter(prefix="/api/auth", tags=["auth"])


def _tokens(user: User, access: str, refresh: str, ends: datetime) -> TokensOut:
    return TokensOut(access=access, refresh=refresh, expires_in=max(0, int((ends - utcnow()).total_seconds())), user=UserOut.model_validate(user))


@router.post("/login", response_model=TokensOut)
def login(body: LoginIn, request: Request, session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    tokens = auth.login(
        session, settings, body.email, body.password, body.as_admin, client_ip(request), request.headers.get("user-agent", "")
    )
    return _tokens(*tokens)


@router.post("/refresh", response_model=TokensOut)
def refresh(body: RefreshIn, session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    return _tokens(*auth.refresh(session, settings, body.refresh))


@router.post("/logout", status_code=204)
def logout(body: RefreshIn, session: Session = Depends(get_session)):
    auth.logout(session, body.refresh)
    return Response(status_code=204)


@router.post("/change-password", response_model=TokensOut)
def change_password(
    body: ChangePasswordIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)
):
    # 422, not 401: a client reads 401 as "your session expired".
    if not verify_password(body.current, user.password_hash):
        raise HTTPException(422, "Your current password is wrong.")
    if (msg := check_password_rule(body.new)) is not None:
        raise HTTPException(422, msg)
    user.password_hash = hash_password(body.new)
    user.must_change_password = False
    auth.revoke_all(session, user.id)  # signs out every other session
    refresh, ends = auth.issue_refresh(session, user, settings, client_ip(request), request.headers.get("user-agent", ""))
    session.commit()
    return _tokens(user, auth.access_token(user, settings, ends), refresh, ends)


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
