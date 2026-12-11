from dataclasses import asdict

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.deps import current_user, get_session
from app.services import limits
from app.models import User
from app.schemas.auth import UserOut

router = APIRouter(prefix="/api/me", tags=["me"])


@router.get("", response_model=UserOut)
def me(user: User = Depends(current_user)):
    return user


@router.get("/usage")
def my_usage(user: User = Depends(current_user), session: Session = Depends(get_session)):
    return asdict(limits.usage_for(session, user))
