from pydantic import BaseModel, Field


class UserIn(BaseModel):
    name: str = Field(max_length=120)
    email: str = Field(max_length=254)
    department: str = Field(default="", max_length=120)
    role: str = Field(default="user", pattern="^(user|admin|super_admin)$")
    password: str = Field(default="", max_length=256)  # empty = the server makes one


class UserPatch(BaseModel):
    role: str | None = Field(default=None, pattern="^(user|admin|super_admin)$")
    name: str | None = Field(default=None, min_length=1, max_length=120)
    department: str | None = Field(default=None, max_length=120)


class LimitsIn(BaseModel):
    plan_id: str | None = None
    monthly_override: int | None = Field(default=None, ge=0, le=100000)
    daily_override: int | None = Field(default=None, ge=0, le=10000)
    allowed_provider_ids: list[str] | None = None


class TopupIn(BaseModel):
    extra_generations: int = Field(ge=1, le=100000)
    reason: str = Field(default="", max_length=255)


class PlanIn(BaseModel):
    id: str | None = None
    name: str = Field(max_length=60)
    monthly_generations: int = Field(ge=0, le=100000)
    daily_generations: int = Field(ge=0, le=10000)
    max_upload_mb: int = Field(ge=1, le=500)
    is_default: bool = False


class SettingsIn(BaseModel):
    signup_open: bool | None = None
    allowed_domains: list[str] | None = None
    retention_days: int | None = Field(default=None, ge=7, le=3650)
    outside_models: bool | None = None  # Gemini, Claude, OpenAI
