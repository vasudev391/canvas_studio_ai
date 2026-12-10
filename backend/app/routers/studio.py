"""Chats, generation, SRS reading and reference projects — all scoped to the signed-in user."""

import base64
import re
import time
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.config import Settings
from app.db import utcnow
from app.deps import current_user, get_session, get_settings
from app.models import AttachmentRow, Chat, DesignProfileRow, Message, Project, Revision, Style, User
from app.routers.llm import get_provider
from app.schemas.studio import AnalyzeIn, ChatIn, ChatPatch, FileIn, GenerateIn, ProjectIn, WidgetPatch
from app.serializers import chat_json, project_json, revision_json
from app.services import limits
from app.services.llm_client import SRS_SYSTEM, extract_html, extract_json, system_prompt

router = APIRouter(prefix="/api", tags=["studio"])

DOC_CHARS = 60000


def _own_chat(session: Session, user: User, chat_id: str) -> Chat:
    c = session.get(Chat, chat_id)
    if c is None or c.user_id != user.id or c.deleted_at is not None:
        raise HTTPException(404, "That chat wasn't found.")
    return c


def _own_project(session: Session, user: User, project_id: str) -> Project:
    p = session.get(Project, project_id)
    if p is None or p.owner_id != user.id or p.deleted_at is not None:
        raise HTTPException(404, "That project wasn't found.")
    return p


# ------------------------------------------------------------------ chats


@router.get("/chats")
def list_chats(user: User = Depends(current_user), session: Session = Depends(get_session)):
    rows = session.scalars(select(Chat).where(Chat.user_id == user.id, Chat.deleted_at.is_(None)).order_by(Chat.updated_at.desc())).all()
    return {"chats": [chat_json(session, c) for c in rows]}


@router.post("/chats")
def create_chat(body: ChatIn, user: User = Depends(current_user), session: Session = Depends(get_session)):
    if body.project_id:
        _own_project(session, user, body.project_id)
    if body.style_id:
        from app.routers.collab import visible_style

        visible_style(session, user, body.style_id)
    c = Chat(user_id=user.id, project_id=body.project_id, style_id=body.style_id, title=body.title.strip() or "Untitled", input_kind=body.input)
    session.add(c)
    session.commit()
    return chat_json(session, c)


@router.get("/chats/{chat_id}")
def get_chat(chat_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    return chat_json(session, _own_chat(session, user, chat_id))


@router.patch("/chats/{chat_id}", status_code=204)
def patch_chat(chat_id: str, body: ChatPatch, user: User = Depends(current_user), session: Session = Depends(get_session)):
    c = _own_chat(session, user, chat_id)
    if body.title is not None:
        c.title = body.title.strip() or c.title
    if body.archived is not None:
        c.archived = body.archived
    session.commit()
    return Response(status_code=204)


@router.delete("/chats/{chat_id}", status_code=204)
def delete_chat(chat_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    _own_chat(session, user, chat_id).deleted_at = utcnow()
    session.commit()
    return Response(status_code=204)


# ------------------------------------------------------------- generation


def _save_files(session: Session, settings: Settings, user: User, message_id: str, files: list[FileIn]) -> None:
    max_bytes = limits.default_plan(session).max_upload_mb * 1024 * 1024
    folder = Path(settings.storage_dir) / "uploads" / user.id
    for f in files:
        raw = b""
        if f.data_url and "," in f.data_url:
            raw = base64.b64decode(f.data_url.split(",", 1)[1], validate=False)
        size = len(raw) or len((f.text or "").encode())
        if size > max_bytes:
            raise HTTPException(422, f"{f.name} is bigger than {max_bytes // (1024 * 1024)} MB.")
        a = AttachmentRow(message_id=message_id, user_id=user.id, file_name=f.name, mime=f.mime, size_bytes=size, text_excerpt=(f.text or "")[:DOC_CHARS])
        session.add(a)
        if raw:
            session.flush()
            folder.mkdir(parents=True, exist_ok=True)
            safe = re.sub(r"[^\w.\-]", "_", f.name)[:100]
            path = folder / f"{a.id}-{safe}"
            path.write_bytes(raw)
            a.storage_path = str(path)


def _label(n: int) -> str:
    return chr(ord("A") + n) if n < 26 else f"R{n + 1}"


def _call(request: Request, settings: Settings, provider, messages, temperature):
    fn = request.app.state.llm
    return fn(provider, messages, temperature)


@router.post("/generate-ui")
def generate(body: GenerateIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    chat = _own_chat(session, user, body.chat_id)
    limits.check(session, user)
    provider = get_provider(session, body.provider_id, user)

    profile, project_name = None, None
    if chat.style_id:
        st = session.get(Style, chat.style_id)
        if st is not None and st.deleted_at is None:
            profile, project_name = st.profile_json, f"{st.name} (shared style)"
    elif chat.project_id:
        row = session.get(DesignProfileRow, chat.project_id)
        profile = row.profile_json if row else None
        proj = session.get(Project, chat.project_id)
        project_name = proj.name if proj else None

    previous = session.scalar(select(Revision).where(Revision.chat_id == chat.id).order_by(Revision.created_at.desc(), Revision.id.desc()))
    vision = bool((provider.settings_json or {}).get("vision"))
    text = body.prompt
    for f in body.files:
        if f.text:
            text += f"\n\n--- {f.name} ---\n{f.text[:DOC_CHARS]}"
    if previous:
        text = f"Current prototype (change it as asked, keep the rest):\n```html\n{previous.html}\n```\n\n{text}"
    content: list | str = text
    images = [f for f in body.files if f.data_url and f.mime.startswith("image/")]
    if vision and images:
        content = [{"type": "text", "text": text}] + [{"type": "image_url", "image_url": {"url": f.data_url}} for f in images]
    messages = [{"role": "system", "content": system_prompt(profile, project_name)}, {"role": "user", "content": content}]

    user_msg = Message(chat_id=chat.id, sender="user", text=body.prompt)
    session.add(user_msg)
    session.flush()
    _save_files(session, settings, user, user_msg.id, body.files)

    temp = float(((provider.settings_json or {}).get("temperature") or {}).get("html", 0.15))
    start = time.perf_counter()
    try:
        answer, usage = _call(request, settings, provider, messages, temp)
    except Exception as e:  # noqa: BLE001 — shown to the user, recorded for admins
        seconds = time.perf_counter() - start
        session.add(Message(chat_id=chat.id, sender="ai", text=f"The model failed: {e}", error=str(e)[:2000]))
        chat.updated_at = utcnow()
        session.commit()
        limits.record(session, user, kind="generate", provider_id=provider.id, model=provider.model, success=False, error=str(e), seconds=seconds, chat_id=chat.id)
        raise HTTPException(502, f"The model failed: {e}")
    seconds = time.perf_counter() - start

    html, note = extract_html(answer)
    revision = None
    if html:
        count = session.scalar(select(func.count(Revision.id)).where(Revision.chat_id == chat.id)) or 0
        revision = Revision(chat_id=chat.id, label=_label(count), note=(note or body.prompt)[:255], html=html, model=provider.model, seconds=round(seconds, 1), created_by=user.id)
        session.add(revision)
    reply = note or ("Done." if html else answer[:2000])
    session.add(Message(chat_id=chat.id, sender="ai", text=reply, revision_id=revision.label if revision else None, error="" if html else "no html"))
    chat.updated_at = utcnow()
    session.commit()
    limits.record(
        session, user, kind="generate", provider_id=provider.id, model=provider.model, success=bool(html), error="" if html else "No HTML in the answer",
        prompt_tokens=int(usage.get("prompt_tokens", 0)), completion_tokens=int(usage.get("completion_tokens", 0)), seconds=seconds, chat_id=chat.id,
    )
    return {"reply": reply, "revision": revision_json(revision) if revision else None}


@router.post("/analyze-brd")
def analyze(body: AnalyzeIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    limits.check(session, user)
    provider = get_provider(session, body.provider_id, user)
    messages = [{"role": "system", "content": SRS_SYSTEM}, {"role": "user", "content": f"--- {body.file.name} ---\n{(body.file.text or '')[:DOC_CHARS]}"}]
    start = time.perf_counter()
    try:
        answer, usage = _call(request, settings, provider, messages, 0.2)
    except Exception as e:  # noqa: BLE001
        limits.record(session, user, kind="srs", provider_id=provider.id, model=provider.model, success=False, error=str(e), seconds=time.perf_counter() - start)
        raise HTTPException(502, f"The model failed: {e}")
    data = extract_json(answer)
    limits.record(
        session, user, kind="srs", provider_id=provider.id, model=provider.model, success=data is not None, error="" if data else "No JSON in the answer",
        prompt_tokens=int(usage.get("prompt_tokens", 0)), completion_tokens=int(usage.get("completion_tokens", 0)), seconds=time.perf_counter() - start,
    )
    if data is None:
        raise HTTPException(502, "The model didn't answer with a screen list. Try again.")
    return {"summary": data.get("summary", ""), "screens": data.get("screens", []), "questions": data.get("questions", [])}


# -------------------------------------------------------------- projects


@router.get("/projects")
def list_projects(user: User = Depends(current_user), session: Session = Depends(get_session)):
    rows = session.scalars(select(Project).where(Project.owner_id == user.id, Project.deleted_at.is_(None)).order_by(Project.created_at.desc())).all()
    counts = dict(session.execute(select(Chat.project_id, func.count(Chat.id)).where(Chat.deleted_at.is_(None)).group_by(Chat.project_id)).all())
    return {"projects": [project_json(p, counts.get(p.id, 0)) for p in rows]}


@router.post("/projects")
def create_project(body: ProjectIn, user: User = Depends(current_user), session: Session = Depends(get_session)):
    profile = body.profile or {}
    p = Project(owner_id=user.id, name=body.name.strip(), state_management=body.state_management, widget_count=len(profile.get("widgets", [])))
    session.add(p)
    session.flush()
    session.add(DesignProfileRow(project_id=p.id, profile_json=profile, scanned_files=int(profile.get("scanned_files", len(body.files)))))
    session.commit()
    return project_json(p)


@router.get("/projects/{project_id}/profile")
def get_profile(project_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    _own_project(session, user, project_id)
    row = session.get(DesignProfileRow, project_id)
    return row.profile_json if row else {}


@router.patch("/projects/{project_id}/widgets/{widget}", status_code=204)
def set_reuse(project_id: str, widget: str, body: WidgetPatch, user: User = Depends(current_user), session: Session = Depends(get_session)):
    _own_project(session, user, project_id)
    row = session.get(DesignProfileRow, project_id)
    if row is None:
        raise HTTPException(404, "That project has no design profile.")
    profile = dict(row.profile_json or {})
    profile["widgets"] = [{**w, "reuse": body.reuse} if w.get("name") == widget else w for w in profile.get("widgets", [])]
    row.profile_json = profile
    session.commit()
    return Response(status_code=204)


@router.delete("/projects/{project_id}", status_code=204)
def delete_project(project_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    _own_project(session, user, project_id).deleted_at = utcnow()
    session.commit()
    return Response(status_code=204)
