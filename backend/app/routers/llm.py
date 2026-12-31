from datetime import UTC, datetime

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import or_, select, update
from sqlalchemy.orm import Session

from app.config import Settings
from app.deps import client_ip, current_user, get_session, get_settings
from app.models import LlmProviderRow, User, UserLimit
from app.schemas.studio import IdIn, ProviderIn
from app.serializers import provider_json
from app.services import addresses, audit, gcloud, llm_client, outside, running
from app.services.secrets import encrypt

router = APIRouter(prefix="/api/llm", tags=["ai models"])


def _apply(p: LlmProviderRow, body: ProviderIn, settings: Settings) -> None:
    moved = p.kind is not None and p.kind != body.kind and {p.kind, body.kind} & outside.SERVICES.keys()
    p.name, p.kind, p.base_url, p.model = body.name, body.kind, body.base_url, body.model
    if moved:
        p.api_key_encrypted = ""  # one service's key is not for another
    extra = {k: v for k, v in (body.model_extra or {}).items() if k not in ("id", "has_api_key", "last_test", "api_key", "editable", "personal", "source")}
    p.settings_json = {**(p.settings_json or {}), **extra}
    if body.kind in outside.SERVICES:
        p.base_url = outside.shown_url(body.kind)
        p.settings_json = {k: v for k, v in p.settings_json.items() if k not in outside.OWN_WAY}
    if body.api_key is not None:  # empty string clears it
        p.api_key_encrypted = encrypt(body.api_key.strip(), settings.key_encryption_key or settings.jwt_secret)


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
    _only_if_allowed(session, p.kind)
    return p


def _only_if_allowed(session: Session, kind: str) -> None:
    if kind in outside.SERVICES and not outside.allowed(session):
        raise HTTPException(403, outside.OFF)


def _check(session: Session, user: User, body: ProviderIn) -> None:
    """The server will call this address, so it must be on the company network, for
    admins too. The outside services have fixed ones, and need an admin's yes."""
    if not _is_admin(user) and _allowed(session, user):
        raise HTTPException(403, "An admin chose which AI models your account can use, so you can't add your own.")
    extra = body.model_extra or {}
    if body.kind in outside.SERVICES:
        _only_if_allowed(session, body.kind)
        if extra.get("google_sign_in") == "pc" and not _is_admin(user):
            raise HTTPException(403, "Only an admin can use the Google Cloud sign-in of this computer. Use a service account file.")
        if why := outside.problem(body.kind, body.api_key, extra):
            raise HTTPException(422, why)
        return
    if why := addresses.problem(body.base_url, *(str(extra.get(k) or "") for k in ("chat_path", "models_path")), must_exist=False):
        raise HTTPException(422, why)


@router.get("/providers")
def providers(user: User = Depends(current_user), session: Session = Depends(get_session)):
    rows = session.scalars(select(LlmProviderRow).where(or_(LlmProviderRow.owner_id.is_(None), LlmProviderRow.owner_id == user.id)).order_by(LlmProviderRow.name)).all()
    allowed = _allowed(session, user)
    if allowed and not _is_admin(user):
        rows = [p for p in rows if p.id in allowed]
    active = next((p.id for p in rows if p.id == user.llm_provider_id), None) or next((p.id for p in rows if p.is_active), None)
    return {"providers": [provider_json(p, _editable(p, user)) for p in rows], "active_id": active, "outside_allowed": outside.allowed(session)}


@router.post("/providers")
def create(body: ProviderIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    """An admin adds a model for everyone; anyone else adds one for themselves."""
    _check(session, user, body)
    p = LlmProviderRow(created_by=user.id, owner_id=None if _is_admin(user) else user.id, settings_json={})
    _apply(p, body, settings)
    if body.copy_key_from:
        other = _mine_to_edit(session, user, body.copy_key_from)
        if (other.kind, other.base_url) != (p.kind, p.base_url):
            raise HTTPException(422, "The key of one server isn't used for another. Enter the key.")
        p.api_key_encrypted = other.api_key_encrypted
    session.add(p)
    session.flush()
    _keep_one_active(session)
    audit.log(session, user, "model.create", "llm_provider", p.id, after={"name": p.name, "base_url": p.base_url, "model": p.model}, ip=client_ip(request))
    session.commit()
    return provider_json(p)


def _keep_one_active(session: Session) -> None:
    """Without one in use, people who have no model of their own can't build.
    One outside the company is only ever used because somebody chose it."""
    shared = session.scalars(select(LlmProviderRow).where(LlmProviderRow.owner_id.is_(None)).order_by(LlmProviderRow.name)).all()
    inside = [p for p in shared if p.kind not in outside.SERVICES]
    if inside and not any(p.is_active for p in shared):
        inside[0].is_active = True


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
    _check(session, user, body)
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
    session.flush()
    _keep_one_active(session)
    session.commit()
    return Response(status_code=204)


@router.post("/active", status_code=204)
def set_active(body: IdIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    """An admin picks the model everyone starts with; anyone else picks their own."""
    p = session.get(LlmProviderRow, body.id)
    if not _visible(p, user):
        _404()
    _only_if_allowed(session, p.kind)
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


def _as_filled_in(body: ProviderIn, user: User, session: Session, settings: Settings) -> LlmProviderRow:
    """The model of the form, not saved, with the saved key when none was typed."""
    pid = (body.model_extra or {}).get("id")
    saved = session.get(LlmProviderRow, pid) if pid else None
    if saved is not None and not _visible(saved, user):
        _404()
    if saved is not None and not _editable(saved, user):
        _only_if_allowed(session, saved.kind)
        return saved  # as saved: a changed address would receive the shared key
    _check(session, user, body)
    p = LlmProviderRow(owner_id=None if _is_admin(user) else user.id, kind=saved.kind if saved else None, settings_json=dict(saved.settings_json) if saved else {}, api_key_encrypted=saved.api_key_encrypted if saved else "")
    _apply(p, body, settings)
    return p


@router.post("/models")
def models(body: ProviderIn, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    """What the key in the form gives, before anything is saved."""
    p = _as_filled_in(body, user, session, settings)
    session.commit()  # don't hold the database while the service answers
    result = llm_client.models(p, key_secret=settings.key_encryption_key or settings.jwt_secret)
    return {**result, "at": datetime.now(UTC).isoformat()}


def _may_sign_in(session: Session, user: User) -> None:
    if not _is_admin(user):
        raise HTTPException(403, "Only an admin can use the Google Cloud sign-in of this computer.")
    _only_if_allowed(session, "geminiCloud")


@router.get("/google")
def google(user: User = Depends(current_user), session: Session = Depends(get_session)):
    """Is this computer signed in to Google Cloud, and to which projects?"""
    _may_sign_in(session, user)
    session.commit()
    return gcloud.status()


@router.post("/google/sign-in")
def google_sign_in(request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    """Opens Google's sign-in page on the computer that runs this server."""
    _may_sign_in(session, user)
    try:
        gcloud.sign_in()
    except RuntimeError as e:
        raise HTTPException(422, str(e)) from None
    audit.log(session, user, "model.google_sign_in", "llm_provider", ip=client_ip(request))
    session.commit()
    return {"busy": True}


@router.post("/test")
def test(body: ProviderIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    p = _as_filled_in(body, user, session, settings)
    with running.job(session, user, limited=False):
        session.commit()  # the test can take a minute; don't hold the database meanwhile
        result = request.app.state.llm_probe(p, key_secret=settings.key_encryption_key or settings.jwt_secret)
    return {**result, "at": datetime.now(UTC).isoformat()}


def _404():
    raise HTTPException(404, "That AI model wasn't found.")
