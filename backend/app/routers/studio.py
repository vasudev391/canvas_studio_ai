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
from app.schemas.studio import AnalyzeIn, ChatIn, ChatPatch, FileIn, GenerateIn, PlanIn, ProjectIn, WidgetPatch
from app.serializers import chat_json, project_json, revision_json
from app.services import intake, limits
from app.services.llm_client import CUT_OFF, PLAN_SYSTEM, SRS_SYSTEM, CutOff, clean_plan, cut_off, doc_chars, extract_html, extract_json, plan_text, system_prompt

router = APIRouter(prefix="/api", tags=["studio"])

DOC_CHARS = 60000
APPROVED = "Approved the plan. Build it."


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
    root = Path(settings.storage_dir)
    folder = root / "uploads" / user.id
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
            a.storage_path = path.relative_to(root).as_posix()  # relative, so the folder can move


def _label(n: int) -> str:
    return chr(ord("A") + n) if n < 26 else f"R{n + 1}"


def _call(request: Request, settings: Settings, provider, messages, temperature):
    fn = request.app.state.llm
    return fn(provider, messages, temperature)


def _reference(session: Session, chat: Chat) -> tuple[dict | None, str | None]:
    """The design profile to follow: a shared style, else the reference project."""
    if chat.style_id:
        st = session.get(Style, chat.style_id)
        if st is not None and st.deleted_at is None:
            return st.profile_json, f"{st.name} (shared style)"
        return None, None
    if chat.project_id:
        row = session.get(DesignProfileRow, chat.project_id)
        proj = session.get(Project, chat.project_id)
        return (row.profile_json if row else None), (proj.name if proj else None)
    return None, None


def _content(text: str, files: list[FileIn], provider) -> list | str:
    """The user turn: text plus documents, and screenshots when the model reads images."""
    vision, room = bool((provider.settings_json or {}).get("vision")), doc_chars(provider)
    for f in files:
        if f.text:
            text += f"\n\n--- {f.name} ---\n{f.text[:room]}"
            if len(f.text) > room:
                text += "\n[The rest of this document was too long to include. Say so in the summary.]"
            room = max(0, room - len(f.text))
    images = [f for f in files if f.data_url and f.mime.startswith("image/")]
    if vision and images:
        return [{"type": "text", "text": text}] + [{"type": "image_url", "image_url": {"url": f.data_url}} for f in images]
    return text


def _stored_files(session: Session, settings: Settings, message_id: str) -> list[FileIn]:
    """Files saved with an earlier message: documents as text, images from storage."""
    out = []
    for a in session.scalars(select(AttachmentRow).where(AttachmentRow.message_id == message_id)):
        data_url = None
        path = Path(settings.storage_dir) / a.storage_path
        if a.storage_path and a.mime.startswith("image/") and path.is_file():
            data_url = f"data:{a.mime};base64," + base64.b64encode(path.read_bytes()).decode()
        out.append(FileIn(name=a.file_name, mime=a.mime, data_url=data_url, text=a.text_excerpt or None))
    return out


def _open_request(session: Session, chat: Chat) -> tuple[list[Message], dict | None, list[str]]:
    """My messages since the last screen was built, the plan still waiting, and
    the conversation of both sides. A reply to a plan or a question only makes
    sense together with these."""
    asked, waiting, talk, chatting = [], None, [], False
    for m in session.scalars(select(Message).where(Message.chat_id == chat.id).order_by(Message.created_at, Message.id)):
        if m.revision_id:
            asked, waiting, talk = [], None, []
        elif m.sender == "user":
            if m.text == APPROVED:
                continue
            chatting = intake.small_talk(m.text) and not session.scalar(select(AttachmentRow.id).where(AttachmentRow.message_id == m.id))
            if not chatting:
                asked.append(m)
                talk.append(f"User: {m.text[:1000]}")
        elif m.plan_json:
            if m.plan_json.get("status") == "waiting":
                waiting = m.plan_json
        elif not chatting and not m.error:
            talk.append(f"You: {m.text[:500]}")
    return asked, waiting, talk


def _say(session: Session, chat: Chat, text: str) -> Message:
    m = Message(chat_id=chat.id, sender="ai", text=text)
    session.add(m)
    chat.updated_at = utcnow()
    session.commit()
    return m


def _usage(usage: dict) -> dict:
    return {"prompt_tokens": int(usage.get("prompt_tokens", 0)), "completion_tokens": int(usage.get("completion_tokens", 0))}


@router.post("/plan-ui")
def plan(body: PlanIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    """Reads the request, documents and screenshots. A proper request gets a plan
    and questions; anything else gets a reply (plan = null) asking for what is
    missing. Builds nothing; the owner approves through /generate-ui."""
    chat = _own_chat(session, user, body.chat_id)
    asked, waiting, talk = _open_request(session, chat)
    if not body.files and intake.small_talk(body.prompt):
        reply = intake.small_talk_reply(body.prompt, waiting is not None)
        session.add(Message(chat_id=chat.id, sender="user", text=body.prompt))
        session.flush()
        return {"message_id": _say(session, chat, reply).id, "plan": None, "reply": reply, "steps": []}
    limits.check(session, user)  # no point planning what can't be built
    provider = get_provider(session, body.provider_id, user)
    profile, project_name = _reference(session, chat)
    vision = bool((provider.settings_json or {}).get("vision"))
    text = f"Request: {body.prompt}"
    if asked:
        text = "The conversation so far, oldest first:\n" + "\n".join(talk[-12:]) + f"\n\nTheir latest message: {body.prompt}"
    if waiting:
        text += "\n\nYour last plan, which they have not approved. Update it with the latest message:\n" + plan_text(waiting)
        text += "\nYou asked: " + " / ".join(q["question"] for q in waiting.get("questions") or [])
    if session.scalar(select(Revision.id).where(Revision.chat_id == chat.id)):
        text += "\n\nThis chat already has a screen; the message may be a change to it."
    if project_name:
        text += f"\nThe screens must follow the reference \"{project_name}\"."
    files = [f for m in asked for f in _stored_files(session, settings, m.id)] + body.files
    messages = [{"role": "system", "content": PLAN_SYSTEM}, {"role": "user", "content": _content(text, files, provider)}]

    user_msg = Message(chat_id=chat.id, sender="user", text=body.prompt)
    session.add(user_msg)
    session.flush()
    _save_files(session, settings, user, user_msg.id, body.files)
    # Before the model is called: an open change locks the whole SQLite file, and
    # nobody could save anything until the model has answered.
    session.commit()

    if (problem := intake.cant_read(body.files, vision, body.prompt)) is not None:
        return {"message_id": _say(session, chat, problem).id, "plan": None, "reply": problem, "steps": []}

    temp = float(((provider.settings_json or {}).get("temperature") or {}).get("questions", 0.2))
    start = time.perf_counter()
    try:
        answer, usage = _call(request, settings, provider, messages, temp)
    except Exception as e:  # noqa: BLE001
        session.add(Message(chat_id=chat.id, sender="ai", text=f"The model failed: {e}", error=str(e)[:2000]))
        session.commit()
        limits.record(session, user, kind="plan", provider_id=provider.id, model=provider.model, success=False, error=str(e), seconds=time.perf_counter() - start, chat_id=chat.id)
        raise HTTPException(502, f"The model failed: {e}")
    seconds = time.perf_counter() - start
    data = extract_json(answer)
    if data and str(data.get("kind") or "ui").strip().lower() in ("unclear", "other"):
        reply = str(data.get("reply") or "").strip()[:1500] or intake.UNCLEAR
        ai = _say(session, chat, reply)
        limits.record(session, user, kind="plan", provider_id=provider.id, model=provider.model, success=True, seconds=seconds, chat_id=chat.id, **_usage(usage))
        return {"message_id": ai.id, "plan": None, "reply": reply, "steps": []}
    if not data or not (data.get("summary") or data.get("questions")):
        msg = "The model didn't send a plan. Try again, or describe the screen in other words."
        session.add(Message(chat_id=chat.id, sender="ai", text=msg, error="no plan"))
        session.commit()
        limits.record(session, user, kind="plan", provider_id=provider.id, model=provider.model, success=False, error="No JSON plan", seconds=seconds, chat_id=chat.id, **_usage(usage))
        raise HTTPException(502, msg)
    planned = {**clean_plan(data), "user_message_id": user_msg.id, "request_ids": [m.id for m in asked] + [user_msg.id]}
    ai = Message(chat_id=chat.id, sender="ai", text=planned["summary"], plan_json=planned)
    session.add(ai)
    chat.updated_at = utcnow()
    session.commit()
    limits.record(session, user, kind="plan", provider_id=provider.id, model=provider.model, success=True, seconds=seconds, chat_id=chat.id, **_usage(usage))
    return {"message_id": ai.id, "plan": planned, "steps": [f"Read {len(body.files)} file{'' if len(body.files) == 1 else 's'}"] if body.files else []}


@router.post("/generate-ui")
def generate(body: GenerateIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    chat = _own_chat(session, user, body.chat_id)
    limits.check(session, user)
    provider = get_provider(session, body.provider_id, user)
    profile, project_name = _reference(session, chat)

    if not body.plan_message_id and not body.files and intake.small_talk(body.prompt):
        session.add(Message(chat_id=chat.id, sender="user", text=body.prompt))
        session.flush()
        reply = intake.small_talk_reply(body.prompt)
        _say(session, chat, reply)
        return {"reply": reply, "revision": None}

    files, text, plan_msg = body.files, body.prompt, None
    if body.plan_message_id:
        plan_msg = session.get(Message, body.plan_message_id)
        if plan_msg is None or plan_msg.chat_id != chat.id or not plan_msg.plan_json:
            raise HTTPException(404, "That plan wasn't found.")
        if plan_msg.plan_json.get("status") == "approved":
            raise HTTPException(409, "This plan was already built.")
        agreed = {**plan_msg.plan_json, "answers": [a[:500] for a in body.answers]}
        ids = agreed.get("request_ids") or [agreed.get("user_message_id") or ""]
        originals = [m for m in (session.get(Message, i) for i in ids) if m is not None]
        files = [f for m in originals for f in _stored_files(session, settings, m.id)]
        text = "\n\n".join(x for x in [*(m.text for m in originals), plan_text(agreed), body.prompt] if x.strip())
        plan_msg.plan_json = {**agreed, "status": "approved"}

    previous = session.scalar(select(Revision).where(Revision.chat_id == chat.id).order_by(Revision.created_at.desc(), Revision.id.desc()))
    if previous:
        text = f"Current prototype (change it as asked, keep the rest):\n```html\n{previous.html}\n```\n\n{text}"
    messages = [{"role": "system", "content": system_prompt(profile, project_name)}, {"role": "user", "content": _content(text, files, provider)}]

    shown = body.prompt.strip() or (APPROVED if plan_msg else "")
    user_msg = Message(chat_id=chat.id, sender="user", text=shown)
    session.add(user_msg)
    session.flush()
    if not plan_msg:
        _save_files(session, settings, user, user_msg.id, body.files)
    session.commit()  # see plan(): never hold the database while the model works

    temp = float(((provider.settings_json or {}).get("temperature") or {}).get("html", 0.15))
    start = time.perf_counter()
    usage: dict = {}
    try:
        answer, usage = _call(request, settings, provider, messages, temp)
        if cut_off(answer):
            raise CutOff(CUT_OFF)
    except Exception as e:  # noqa: BLE001 — shown to the user, recorded for admins
        seconds = time.perf_counter() - start
        shown_error = str(e) if isinstance(e, CutOff) else f"The model failed: {e}"
        if plan_msg:  # let them approve again
            plan_msg.plan_json = {**plan_msg.plan_json, "status": "waiting"}
        session.add(Message(chat_id=chat.id, sender="ai", text=shown_error, error=str(e)[:2000]))
        chat.updated_at = utcnow()
        session.commit()
        limits.record(session, user, kind="generate", provider_id=provider.id, model=provider.model, success=False, error=str(e), seconds=seconds, chat_id=chat.id, **_usage(usage))
        raise HTTPException(502, shown_error)
    seconds = time.perf_counter() - start

    html, note = extract_html(answer)
    revision = None
    if html:
        count = session.scalar(select(func.count(Revision.id)).where(Revision.chat_id == chat.id)) or 0
        revision = Revision(chat_id=chat.id, label=_label(count), note=(note or shown or "Built from the plan")[:255], html=html, model=provider.model, seconds=round(seconds, 1), created_by=user.id)
        session.add(revision)
    reply = note or ("Done." if html else answer[:2000])
    session.add(Message(chat_id=chat.id, sender="ai", text=reply, revision_id=revision.label if revision else None, error="" if html or answer.strip() else "no html"))
    chat.updated_at = utcnow()
    session.commit()
    limits.record(
        session, user, kind="generate", provider_id=provider.id, model=provider.model, success=bool(html), error="" if html else "No HTML in the answer",
        seconds=seconds, chat_id=chat.id, **_usage(usage),
    )
    return {"reply": reply, "revision": revision_json(revision) if revision else None}


@router.post("/analyze-brd")
def analyze(body: AnalyzeIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    limits.check(session, user)
    provider = get_provider(session, body.provider_id, user)
    messages = [{"role": "system", "content": SRS_SYSTEM}, {"role": "user", "content": f"--- {body.file.name} ---\n{(body.file.text or '')[:doc_chars(provider)]}"}]
    session.commit()  # see plan()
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
