from fastapi import APIRouter, Depends

from app.deps import current_user
from app.models import User
from app.schemas.auth import UserOut

router = APIRouter(prefix="/api/me", tags=["me"])


@router.get("", response_model=UserOut)
def me(user: User = Depends(current_user)):
    return user
