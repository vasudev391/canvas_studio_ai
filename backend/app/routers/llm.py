from datetime import UTC, datetime

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import select, update
from sqlalchemy.orm import Session

from app.config import Settings
from app.deps import client_ip, current_user, get_session, get_settings, require_admin
from app.models import LlmProviderRow, User, UserLimit
from app.schemas.studio import IdIn, ProviderIn
from app.serializers import provider_json
from app.services import audit
from app.services.secrets import encrypt

router = APIRouter(prefix="/api/llm", tags=["ai models"])


def _apply(p: LlmProviderRow, body: ProviderIn, settings: Settings) -> None:
    p.name, p.kind, p.base_url, p.model = body.name, body.kind, body.base_url, body.model
    extra = {k: v for k, v in (body.model_extra or {}).items() if k not in ("id", "has_api_key", "last_test", "api_key")}
    p.settings_json = {**(p.settings_json or {}), **extra}
    if body.api_key is not None:  # empty string clears it
        p.api_key_encrypted = encrypt(body.api_key, settings.key_encryption_key or settings.jwt_secret)


def get_provider(session: Session, provider_id: str | None, user: User | None = None) -> LlmProviderRow:
    p = session.get(LlmProviderRow, provider_id) if provider_id else None
    p = p or session.scalar(select(LlmProviderRow).where(LlmProviderRow.is_active.is_(True)))
    if p is None:
        raise HTTPException(422, "No AI model is set up yet. Ask an admin to add one.")
    if user is not None:
        limit = session.get(UserLimit, user.id)
        allowed = limit.allowed_provider_ids if limit else None
        if allowed and p.id not in allowed:
            raise HTTPException(403, "Your account can't use this AI model. Ask an admin.")
    return p


@router.get("/providers")
def providers(_: User = Depends(current_user), session: Session = Depends(get_session)):
    rows = session.scalars(select(LlmProviderRow).order_by(LlmProviderRow.name)).all()
    active = next((p.id for p in rows if p.is_active), None)
    return {"providers": [provider_json(p) for p in rows], "active_id": active}


@router.post("/providers")
def create(body: ProviderIn, request: Request, admin: User = Depends(require_admin), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    p = LlmProviderRow(created_by=admin.id, settings_json={})
    _apply(p, body, settings)
    session.add(p)
    session.flush()
    audit.log(session, admin, "model.create", "llm_provider", p.id, after={"name": p.name, "base_url": p.base_url, "model": p.model}, ip=client_ip(request))
    session.commit()
    return provider_json(p)


@router.patch("/providers/{pid}")
def edit(pid: str, body: ProviderIn, request: Request, admin: User = Depends(require_admin), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    p = session.get(LlmProviderRow, pid) or _404()
    before = {"name": p.name, "base_url": p.base_url, "model": p.model}
    _apply(p, body, settings)
    audit.log(session, admin, "model.update", "llm_provider", p.id, before=before, after={"name": p.name, "base_url": p.base_url, "model": p.model}, ip=client_ip(request))
    session.commit()
    return provider_json(p)


@router.delete("/providers/{pid}", status_code=204)
def delete(pid: str, request: Request, admin: User = Depends(require_admin), session: Session = Depends(get_session)):
    p = session.get(LlmProviderRow, pid) or _404()
    audit.log(session, admin, "model.delete", "llm_provider", p.id, before={"name": p.name}, ip=client_ip(request))
    session.delete(p)
    session.commit()
    return Response(status_code=204)


@router.post("/active", status_code=204)
def set_active(body: IdIn, request: Request, admin: User = Depends(require_admin), session: Session = Depends(get_session)):
    p = session.get(LlmProviderRow, body.id) or _404()
    session.execute(update(LlmProviderRow).values(is_active=False))
    p.is_active = True
    audit.log(session, admin, "model.activate", "llm_provider", p.id, after={"name": p.name}, ip=client_ip(request))
    session.commit()
    return Response(status_code=204)


@router.post("/test")
def test(body: ProviderIn, request: Request, _: User = Depends(require_admin), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    pid = (body.model_extra or {}).get("id")
    saved = session.get(LlmProviderRow, pid) if pid else None
    p = LlmProviderRow(settings_json=dict(saved.settings_json) if saved else {}, api_key_encrypted=saved.api_key_encrypted if saved else "")
    _apply(p, body, settings)
    result = request.app.state.llm_probe(p, key_secret=settings.key_encryption_key or settings.jwt_secret)
    return {**result, "at": datetime.now(UTC).isoformat()}


def _404():
    raise HTTPException(404, "That AI model wasn't found.")
