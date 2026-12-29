from datetime import datetime

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.config import Settings
from app.db import utcnow
from app.deps import client_ip, current_user, get_session, get_settings
from app.models import EmailOutbox, User
from app.schemas.auth import ChangePasswordIn, LoginIn, RefreshIn, SignupIn, TokensOut, UserOut
from app.services import app_settings, audit, auth
from app.services.security import check_password_rule, hash_password, verify_password

router = APIRouter(prefix="/api/auth", tags=["auth"])

MAX_WAITING = 100  # anyone can ask for an account without signing in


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


@router.get("/options")
def options(session: Session = Depends(get_session)):
    """What the sign-in page shows before anyone is signed in."""
    return {"signup_open": bool(app_settings.get(session, "signup_open"))}


@router.post("/signup", status_code=202)
def signup(body: SignupIn, request: Request, session: Session = Depends(get_session)):
    if not app_settings.get(session, "signup_open"):
        raise HTTPException(403, "Sign-up is closed. Ask an admin for an account.")
    waiting = session.scalar(select(func.count(User.id)).where(User.status == "pending", User.deleted_at.is_(None))) or 0
    if waiting >= MAX_WAITING:
        raise HTTPException(429, "Too many people are waiting for approval. Ask an admin.")
    user = auth.new_account(session, name=body.name, email=body.email, password=body.password, domains=app_settings.get(session, "allowed_domains"),
                            status="pending", role="user", department=body.department.strip(), reason=body.reason.strip())
    for admin in session.scalars(select(User).where(User.role.in_(auth.ADMIN_ROLES), User.status == "active")):
        session.add(EmailOutbox(to_email=admin.email, template="signup_pending", payload_json={"name": user.name, "email": user.email, "reason": user.reason}))
    audit.log(session, None, "user.signup", "user", user.id, after={"email": user.email}, ip=client_ip(request))
    session.commit()
    return {"detail": "Thanks. An admin will review your request and email you."}
