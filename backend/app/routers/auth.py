from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy.orm import Session

from app.config import Settings
from app.deps import client_ip, current_user, get_session, get_settings
from app.models import User
from app.schemas.auth import ChangePasswordIn, LoginIn, RefreshIn, TokensOut, UserOut
from app.services import auth
from app.services.security import check_password_rule, hash_password, verify_password

router = APIRouter(prefix="/api/auth", tags=["auth"])


def _tokens(user: User, access: str, refresh: str) -> TokensOut:
    return TokensOut(access=access, refresh=refresh, user=UserOut.model_validate(user))


@router.post("/login", response_model=TokensOut)
def login(body: LoginIn, request: Request, session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    user, access, refresh = auth.login(
        session, settings, body.email, body.password, body.as_admin, client_ip(request), request.headers.get("user-agent", "")
    )
    return _tokens(user, access, refresh)


@router.post("/refresh", response_model=TokensOut)
def refresh(body: RefreshIn, session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    return _tokens(*auth.refresh(session, settings, body.refresh))


@router.post("/logout", status_code=204)
def logout(body: RefreshIn, session: Session = Depends(get_session)):
    auth.logout(session, body.refresh)
    return Response(status_code=204)


@router.post("/change-password", status_code=204)
def change_password(body: ChangePasswordIn, user: User = Depends(current_user), session: Session = Depends(get_session)):
    if not verify_password(body.current, user.password_hash):
        raise HTTPException(401, "Your current password is wrong.")
    if (msg := check_password_rule(body.new)) is not None:
        raise HTTPException(422, msg)
    user.password_hash = hash_password(body.new)
    user.must_change_password = False
    auth.revoke_all(session, user.id)
    session.commit()
    return Response(status_code=204)
