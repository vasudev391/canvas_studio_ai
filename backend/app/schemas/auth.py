from datetime import datetime

from pydantic import BaseModel, ConfigDict, Field


class UserOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    name: str
    email: str
    role: str
    status: str
    department: str
    must_change_password: bool
    last_login_at: datetime | None = None
    last_active_at: datetime | None = None
    created_at: datetime | None = None


class LoginIn(BaseModel):
    email: str = Field(max_length=254)
    password: str = Field(max_length=256)
    as_admin: bool = False
    # The web app asks for httpOnly session cookies; the Flutter app keeps using the returned tokens.
    set_cookie: bool = False


class TokensOut(BaseModel):
    access: str
    refresh: str
    user: UserOut


class RefreshIn(BaseModel):
    refresh: str = ""  # empty: read the refresh cookie


class ChangePasswordIn(BaseModel):
    current: str = Field(max_length=256)
    new: str = Field(max_length=256)


class SignupIn(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    email: str = Field(max_length=254)
    password: str = Field(max_length=256)
    department: str = Field(default="", max_length=120)
    reason: str = Field(default="", max_length=1000)
