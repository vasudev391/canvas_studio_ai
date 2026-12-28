import ipaddress
from datetime import UTC, datetime
from urllib.parse import urlsplit

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import or_, select, update
from sqlalchemy.orm import Session

from app.config import Settings
from app.deps import client_ip, current_user, get_session, get_settings
from app.models import LlmProviderRow, User, UserLimit
from app.schemas.studio import IdIn, ProviderIn
from app.serializers import provider_json
from app.services import audit
from app.services.secrets import encrypt

router = APIRouter(prefix="/api/llm", tags=["ai models"])


def _apply(p: LlmProviderRow, body: ProviderIn, settings: Settings) -> None:
    p.name, p.kind, p.base_url, p.model = body.name, body.kind, body.base_url, body.model
    extra = {k: v for k, v in (body.model_extra or {}).items() if k not in ("id", "has_api_key", "last_test", "api_key", "editable", "personal", "source")}
    p.settings_json = {**(p.settings_json or {}), **extra}
    if body.api_key is not None:  # empty string clears it
        p.api_key_encrypted = encrypt(body.api_key, settings.key_encryption_key or settings.jwt_secret)


def _is_admin(user: User) -> bool:
    return user.role in ("admin", "super_admin")


def _allowed(session: Session, user: User) -> list | None:
    """The only shared models this person may use, when an admin set a list."""
    limit = session.get(UserLimit, user.id)
    return (limit.allowed_provider_ids if limit else None) or None


def _visible(p: LlmProviderRow | None, user: User) -> bool:
    return p is not None and p.owner_id in (None, user.id)


def _editable(p: LlmProviderRow, user: User) -> bool:
    """Admins look after the shared models; everyone looks after their own."""
    return p.owner_id == user.id or (p.owner_id is None and _is_admin(user))


def get_provider(session: Session, provider_id: str | None, user: User | None = None) -> LlmProviderRow:
    p = session.get(LlmProviderRow, provider_id) if provider_id else None
    if user is not None:
        if p is not None and not _visible(p, user):
            _404()
        if p is None and user.llm_provider_id:
            mine = session.get(LlmProviderRow, user.llm_provider_id)
            p = mine if _visible(mine, user) else None
    p = p or session.scalar(select(LlmProviderRow).where(LlmProviderRow.is_active.is_(True)))
    if p is None:
        raise HTTPException(422, "No AI model is set up yet. Add one in Settings → AI model.")
    if user is not None:
        allowed = _allowed(session, user)
        if allowed and p.id not in allowed:
            raise HTTPException(403, "Your account can't use this AI model. Ask an admin.")
    return p


def _check_own(session: Session, user: User, body: ProviderIn) -> None:
    """Rules for a model that isn't the admin's: the server will call this address."""
    if _allowed(session, user):
        raise HTTPException(403, "An admin chose which AI models your account can use, so you can't add your own.")
    host = (urlsplit(body.base_url.strip()).hostname or "").lower()
    try:
        ip = ipaddress.ip_address(host)
        ok = ip.is_private and not ip.is_link_local and not ip.is_unspecified
    except ValueError:
        ok = host == "localhost" or host != "metadata.google.internal" and (host.endswith((".local", ".internal", ".lan")) or "njgroup" in host or "njindia" in host)
    if not ok or urlsplit(body.base_url.strip()).scheme not in ("http", "https"):
        raise HTTPException(422, "Use a self-hosted model: an address on this computer or the company network, such as http://10.0.0.5:8000/v1.")


@router.get("/providers")
def providers(user: User = Depends(current_user), session: Session = Depends(get_session)):
    rows = session.scalars(select(LlmProviderRow).where(or_(LlmProviderRow.owner_id.is_(None), LlmProviderRow.owner_id == user.id)).order_by(LlmProviderRow.name)).all()
    allowed = _allowed(session, user)
    if allowed and not _is_admin(user):
        rows = [p for p in rows if p.id in allowed]
    active = next((p.id for p in rows if p.id == user.llm_provider_id), None) or next((p.id for p in rows if p.is_active), None)
    return {"providers": [provider_json(p, _editable(p, user)) for p in rows], "active_id": active}


@router.post("/providers")
def create(body: ProviderIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    """An admin adds a model for everyone; anyone else adds one for themselves."""
    if not _is_admin(user):
        _check_own(session, user, body)
    p = LlmProviderRow(created_by=user.id, owner_id=None if _is_admin(user) else user.id, settings_json={})
    _apply(p, body, settings)
    session.add(p)
    session.flush()
    audit.log(session, user, "model.create", "llm_provider", p.id, after={"name": p.name, "base_url": p.base_url, "model": p.model}, ip=client_ip(request))
    session.commit()
    return provider_json(p)


def _mine_to_edit(session: Session, user: User, pid: str) -> LlmProviderRow:
    p = session.get(LlmProviderRow, pid)
    if not _visible(p, user):
        _404()
    if not _editable(p, user):
        raise HTTPException(403, "Only an admin can change a shared AI model. You can add your own.")
    return p


@router.patch("/providers/{pid}")
def edit(pid: str, body: ProviderIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    p = _mine_to_edit(session, user, pid)
    if not _is_admin(user):
        _check_own(session, user, body)
    before = {"name": p.name, "base_url": p.base_url, "model": p.model}
    _apply(p, body, settings)
    audit.log(session, user, "model.update", "llm_provider", p.id, before=before, after={"name": p.name, "base_url": p.base_url, "model": p.model}, ip=client_ip(request))
    session.commit()
    return provider_json(p)


@router.delete("/providers/{pid}", status_code=204)
def delete(pid: str, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    p = _mine_to_edit(session, user, pid)
    audit.log(session, user, "model.delete", "llm_provider", p.id, before={"name": p.name}, ip=client_ip(request))
    session.execute(update(User).where(User.llm_provider_id == p.id).values(llm_provider_id=None))
    session.delete(p)
    session.commit()
    return Response(status_code=204)


@router.post("/active", status_code=204)
def set_active(body: IdIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    """An admin picks the model everyone starts with; anyone else picks their own."""
    p = session.get(LlmProviderRow, body.id)
    if not _visible(p, user):
        _404()
    if _is_admin(user) and p.owner_id is None:
        session.execute(update(LlmProviderRow).values(is_active=False))
        p.is_active = True
        user.llm_provider_id = None
        audit.log(session, user, "model.activate", "llm_provider", p.id, after={"name": p.name}, ip=client_ip(request))
    else:
        get_provider(session, p.id, user)  # 403 when an admin's list leaves it out
        user.llm_provider_id = p.id
    session.commit()
    return Response(status_code=204)


@router.post("/test")
def test(body: ProviderIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    pid = (body.model_extra or {}).get("id")
    saved = session.get(LlmProviderRow, pid) if pid else None
    if saved is not None and not _visible(saved, user):
        _404()
    if saved is not None and not _editable(saved, user):
        p = saved  # as saved: a changed address would receive the shared key
    else:
        if not _is_admin(user):
            _check_own(session, user, body)
        p = LlmProviderRow(settings_json=dict(saved.settings_json) if saved else {}, api_key_encrypted=saved.api_key_encrypted if saved else "")
        _apply(p, body, settings)
    result = request.app.state.llm_probe(p, key_secret=settings.key_encryption_key or settings.jwt_secret)
    return {**result, "at": datetime.now(UTC).isoformat()}


def _404():
    raise HTTPException(404, "That AI model wasn't found.")
