"""Chats, generation, SRS reading and reference projects — all scoped to the signed-in user."""

import base64
import io
import re
import threading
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
from app.schemas.studio import AnalyzeIn, ChatIn, ChatPatch, CloneIn, FileIn, GenerateIn, PdfIn, PlanIn, ProfileIn, ProjectIn, ReadPartIn, ReferenceIn, RestoreIn, WidgetPatch
from app.serializers import chat_json, chats_json, project_json, revision_json
from app.services import git_source, intake, limits, running
from app.services.llm_client import CUT_OFF, PLAN_SYSTEM, READ_SYSTEM, SRS_SYSTEM, CutOff, as_list, clean_plan, cut_off, design_text, doc_chars, extract_html, extract_json, plan_text, system_prompt

router = APIRouter(prefix="/api", tags=["studio"])

DOC_CHARS = 60000
MAX_IMAGES = 3  # in one request; each takes about as much room as IMAGE_CHARS of text
IMAGE_CHARS = 4000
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
def list_chats(screens: bool = True, user: User = Depends(current_user), session: Session = Depends(get_session)):
    rows = session.scalars(select(Chat).where(Chat.user_id == user.id, Chat.deleted_at.is_(None)).order_by(Chat.updated_at.desc())).all()
    return {"chats": chats_json(session, rows, screens=screens)}


def _check_reference(session: Session, user: User, project_id: str | None, style_id: str | None) -> None:
    if project_id:
        _own_project(session, user, project_id)
    if style_id:
        from app.routers.collab import visible_style

        visible_style(session, user, style_id)


@router.post("/chats")
def create_chat(body: ChatIn, user: User = Depends(current_user), session: Session = Depends(get_session)):
    _check_reference(session, user, body.project_id, body.style_id)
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


@router.put("/chats/{chat_id}/reference")
def set_reference(chat_id: str, body: ReferenceIn, user: User = Depends(current_user), session: Session = Depends(get_session)):
    """Used from the next message on; finished screens stay as they are."""
    c = _own_chat(session, user, chat_id)
    _check_reference(session, user, body.project_id, body.style_id)
    c.project_id, c.style_id = body.project_id or None, body.style_id or None
    session.commit()
    return chat_json(session, c, full=False)


@router.post("/chats/{chat_id}/restore")
def restore(chat_id: str, body: RestoreIn, user: User = Depends(current_user), session: Session = Depends(get_session)):
    """Adds a copy of an old revision as the newest one, so the next change builds on it."""
    c = _own_chat(session, user, chat_id)
    old = session.scalar(select(Revision).where(Revision.chat_id == c.id, Revision.label == body.revision))
    if old is None:
        raise HTTPException(404, "That revision wasn't found.")
    return revision_json(_add_revision(session, c, user, note=f"Restored REV {old.label}", html=old.html, model=old.model))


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
    checked = []  # all of them before the first is written
    for f in files:
        try:
            raw = base64.b64decode(f.data_url.split(",", 1)[1]) if f.data_url else b""
        except ValueError:
            raise HTTPException(422, f"{f.name} arrived damaged. Attach it again.")
        size = len(raw) or len((f.text or "").encode())
        if size > max_bytes:
            raise HTTPException(422, f"{f.name} is bigger than {max_bytes // (1024 * 1024)} MB.")
        checked.append((f, raw, size))
    for f, raw, size in checked:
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


_labels = threading.Lock()


def _add_revision(session: Session, chat: Chat, user: User, announced_by: Message | None = None, **fields) -> Revision:
    """Saves the next revision, with the message that announces it. One at a time:
    a restore during a build would get the same letter."""
    with _labels:
        count = session.scalar(select(func.count(Revision.id)).where(Revision.chat_id == chat.id)) or 0
        new = Revision(chat_id=chat.id, label=_label(count), created_by=user.id, **fields)
        session.add(new)
        chat.updated_at = utcnow()
        if announced_by is not None:
            announced_by.revision_id = new.label
            session.add(announced_by)
        session.commit()
    return new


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
        if proj is not None and proj.deleted_at is None:
            return (row.profile_json if row else None), proj.name
    return None, None


def _content(text: str, files: list[FileIn], provider) -> list | str:
    """The user turn: the documents, then [text], and screenshots when the model
    reads images. A small model follows best what it reads last."""
    docs = ""
    images = [f for f in files if f.data_url and f.mime.startswith("image/")] if (provider.settings_json or {}).get("vision") else []
    if len(images) > MAX_IMAGES:
        docs += f"[{len(images)} pictures were attached; only the first {MAX_IMAGES} are shown here. The notes about the files describe the rest.]\n\n"
        images = images[:MAX_IMAGES]
    if images:
        docs += "Pictures shown, in this order: " + "; ".join(f.name for f in images) + "\n\n"
    # The text can hold the screen being changed, which takes room too.
    room = max(6000, doc_chars(provider) - IMAGE_CHARS * len(images) - len(text))
    for f in files:
        if f.text:
            docs += f"--- {f.name} ---\n{f.text[:room]}"
            if len(f.text) > room:
                docs += "\n[The rest of this document was too long to include. Say so in the summary.]"
            docs += f"\n--- end of {f.name} ---\n\n"
            room = max(0, room - len(f.text))
    text = docs + text
    if images:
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


def _distinct(files: list[FileIn]) -> list[FileIn]:
    """After a failure people send the same files again. The model needs them
    once: the newest document of each name, and each picture."""
    out = {f.name if f.text else f.data_url: f for f in files}
    return list(out.values())


def _failed_request(session: Session, chat: Chat, text: str) -> Message | None:
    """For a retry: my message [text] that got only an error, without that error.
    None when the chat doesn't end that way, as the request may have failed
    before it was saved."""
    newest = session.scalars(select(Message).where(Message.chat_id == chat.id).order_by(Message.created_at.desc(), Message.id.desc()).limit(2)).all()
    if len(newest) < 2:
        return None
    answer, mine = newest
    if answer.sender != "ai" or not answer.error or mine.sender != "user" or mine.text != text:
        return None
    session.delete(answer)
    return mine


def _open_request(session: Session, chat: Chat, before: Message | None = None) -> tuple[list[Message], dict | None, list[str]]:
    """My messages since the last screen was built, the plan still waiting, and
    the conversation of both sides. A reply to a plan or a question only makes
    sense together with these. [before]: only up to this message."""
    asked, waiting, talk, chatting = [], None, [], False
    for m in session.scalars(select(Message).where(Message.chat_id == chat.id).order_by(Message.created_at, Message.id)):
        if m is before:
            break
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
            talk.append(f"You: {m.text[-500:]}")  # what I found in the files comes first, the question last
    return asked, waiting, talk


def _say(session: Session, chat: Chat, text: str) -> Message:
    m = Message(chat_id=chat.id, sender="ai", text=text)
    session.add(m)
    chat.updated_at = utcnow()
    session.commit()
    return m


def _usage(usage: dict) -> dict:
    """Not every server fills these in, or with numbers."""
    def n(key: str) -> int:
        v = usage.get(key) if isinstance(usage, dict) else 0
        return int(v) if isinstance(v, (int, float)) else 0

    return {"prompt_tokens": n("prompt_tokens"), "completion_tokens": n("completion_tokens")}


@router.post("/read-pdf")
def read_pdf(body: PdfIn, user: User = Depends(current_user), session: Session = Depends(get_session)):
    """The text of each page. Browsers can't read most PDFs made by Word."""
    from pypdf import PdfReader

    raw = base64.b64decode(body.data_url.split(",", 1)[-1], validate=False)
    if len(raw) > (max_mb := limits.default_plan(session).max_upload_mb) * 1024 * 1024:
        raise HTTPException(422, f"This PDF is bigger than {max_mb} MB.")
    pages, total = [], 0
    try:
        for page in PdfReader(io.BytesIO(raw)).pages:
            pages.append((page.extract_text() or "").strip())
            total += len(pages[-1])
            if total > DOC_CHARS:
                break
    except Exception:  # noqa: BLE001 — a damaged or locked file is the user's news, not a crash
        raise HTTPException(422, "This PDF couldn't be read. It may be damaged or protected with a password.")
    return {"pages": pages}


@router.post("/read-part")
def read_part(body: ReadPartIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    """Explains one part of an attached file. Saves nothing and doesn't count as a generation."""
    chat = _own_chat(session, user, body.chat_id)
    with running.job(session, user):
        return _read_part(body, request, chat, user, session, settings)


def _read_part(body: ReadPartIn, request: Request, chat: Chat, user: User, session: Session, settings: Settings) -> dict:
    provider = get_provider(session, body.provider_id, user)
    files = [FileIn(name="picture", mime="image/png", data_url=u) for u in body.images]
    text = f"This part: {body.title}" + (f"\n\n{body.text}" if body.text.strip() else "\n\nIt has no text, only pictures.")
    messages = [{"role": "system", "content": READ_SYSTEM}, {"role": "user", "content": _content(text, files, provider)}]
    session.commit()  # see plan()
    start = time.perf_counter()
    try:
        answer, usage = _call(request, settings, provider, messages, 0.1)
    except Exception as e:  # noqa: BLE001
        limits.record(session, user, kind="read", provider_id=provider.id, model=provider.model, success=False, error=str(e), seconds=time.perf_counter() - start, chat_id=chat.id)
        raise HTTPException(502, f"The model failed: {e}")
    limits.record(session, user, kind="read", provider_id=provider.id, model=provider.model, success=True, seconds=time.perf_counter() - start, chat_id=chat.id, **_usage(usage))
    return {"text": answer.strip()[:4000]}


@router.post("/plan-ui")
def plan(body: PlanIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    """Reads the request, documents and screenshots. A proper request gets a plan
    and questions; anything else gets a reply (plan = null) asking for what is
    missing. Builds nothing; the owner approves through /generate-ui."""
    chat = _own_chat(session, user, body.chat_id)
    if not body.files and intake.small_talk(body.prompt):
        reply = intake.small_talk_reply(body.prompt, _open_request(session, chat)[1] is not None)
        session.add(Message(chat_id=chat.id, sender="user", text=body.prompt))
        session.flush()
        return {"message_id": _say(session, chat, reply).id, "plan": None, "reply": reply, "steps": []}
    with running.job(session, user, chat_id=chat.id):  # it also checks the limit: no point planning what can't be built
        return _plan(body, request, chat, user, session, settings)


def _plan(body: PlanIn, request: Request, chat: Chat, user: User, session: Session, settings: Settings) -> dict:
    again = _failed_request(session, chat, body.prompt) if body.retry else None
    if again and not body.files:  # the app doesn't keep files after a refresh
        body.files = _stored_files(session, settings, again.id)
    asked, waiting, talk = _open_request(session, chat, again)
    provider = get_provider(session, body.provider_id, user)
    profile, project_name = _reference(session, chat)
    vision = bool((provider.settings_json or {}).get("vision"))
    text = ""
    if asked:
        text = "The conversation so far, oldest first:\n" + "\n".join(talk[-12:])
    if waiting:
        text += "\n\nYour last plan, which they have not approved. If the latest message changes it, update it:\n" + plan_text(waiting)
        text += "\nYou asked: " + " / ".join(q["question"] for q in waiting.get("questions") or [])
    if session.scalar(select(Revision.id).where(Revision.chat_id == chat.id)):
        text += "\n\nThis chat already has a screen; the message may be a change to it."
    if design := design_text(profile):
        text += f"\n\nThe screens must follow the reference \"{project_name}\":\n{design}"
    text = f"{text}\n\nTheir latest message: {body.prompt}" if asked else f"{text}\n\nRequest: {body.prompt}"
    files = _distinct([f for m in asked for f in _stored_files(session, settings, m.id)] + body.files)
    messages = [{"role": "system", "content": PLAN_SYSTEM}, {"role": "user", "content": _content(text, files, provider)}]

    user_msg = again or Message(chat_id=chat.id, sender="user", text=body.prompt)
    if not again:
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
        if body.findings and "?" not in reply:
            reply += f"\n\n{intake.NEXT_SCREEN}"  # never explain a file and then fall silent
        reply = "\n\n".join([*(f"**{f.title}**\n{f.text}" for f in body.findings), reply])
        ai = _say(session, chat, reply)
        limits.record(session, user, kind="plan", provider_id=provider.id, model=provider.model, success=True, seconds=seconds, chat_id=chat.id, **_usage(usage))
        return {"message_id": ai.id, "plan": None, "reply": reply, "steps": []}
    if not data or not (data.get("summary") or data.get("questions")):
        msg = "The model didn't send a plan. Try again, or describe the screen in other words."
        session.add(Message(chat_id=chat.id, sender="ai", text=msg, error="no plan"))
        session.commit()
        limits.record(session, user, kind="plan", provider_id=provider.id, model=provider.model, success=False, error="No JSON plan", seconds=seconds, chat_id=chat.id, **_usage(usage))
        raise HTTPException(502, msg)
    planned = {**clean_plan(data), "findings": [f.model_dump() for f in body.findings], "user_message_id": user_msg.id, "request_ids": [m.id for m in asked] + [user_msg.id]}
    ai = Message(chat_id=chat.id, sender="ai", text=planned["summary"], plan_json=planned)
    session.add(ai)
    chat.updated_at = utcnow()
    session.commit()
    limits.record(session, user, kind="plan", provider_id=provider.id, model=provider.model, success=True, seconds=seconds, chat_id=chat.id, **_usage(usage))
    return {"message_id": ai.id, "plan": planned, "steps": [f"Read {len(body.files)} file{'' if len(body.files) == 1 else 's'}"] if body.files else []}


@router.post("/generate-ui")
def generate(body: GenerateIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    chat = _own_chat(session, user, body.chat_id)
    if not body.plan_message_id and not body.files and intake.small_talk(body.prompt):
        session.add(Message(chat_id=chat.id, sender="user", text=body.prompt))
        session.flush()
        reply = intake.small_talk_reply(body.prompt)
        _say(session, chat, reply)
        return {"reply": reply, "revision": None}
    with running.job(session, user, chat_id=chat.id, counted=True):
        return _generate(body, request, chat, user, session, settings)


def _generate(body: GenerateIn, request: Request, chat: Chat, user: User, session: Session, settings: Settings) -> dict:
    provider = get_provider(session, body.provider_id, user)
    profile, project_name = _reference(session, chat)
    shown = body.prompt.strip() or (APPROVED if body.plan_message_id else "")
    user_msg = _failed_request(session, chat, shown) if body.retry else None
    again = user_msg is not None
    if again and not body.files:  # the app doesn't keep files after a refresh
        body.files = _stored_files(session, settings, user_msg.id)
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
        files = _distinct([f for m in originals for f in _stored_files(session, settings, m.id)])
        text = "\n\n".join(x for x in [*dict.fromkeys(m.text for m in originals), plan_text(agreed), body.prompt] if x.strip())
        plan_msg.plan_json = {**agreed, "status": "approved"}

    previous = session.scalar(select(Revision).where(Revision.chat_id == chat.id).order_by(Revision.created_at.desc(), Revision.id.desc()))
    if previous:
        text = f"Current prototype (change it as asked, keep the rest):\n```html\n{previous.html}\n```\n\n{text}"
    messages = [{"role": "system", "content": system_prompt(profile, project_name)}, {"role": "user", "content": _content(text, files, provider)}]

    if not again:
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
    reply = note or ("Done." if html else answer[:2000])
    msg = Message(chat_id=chat.id, sender="ai", text=reply, error="" if html or answer.strip() else "no html")
    revision = None
    if html:
        revision = _add_revision(session, chat, user, msg, note=(note or shown or "Built from the plan")[:255], html=html, model=provider.model, seconds=round(seconds, 1))
    else:
        if plan_msg:  # it asked or refused instead of building: the plan still stands
            plan_msg.plan_json = {**plan_msg.plan_json, "status": "waiting"}
        session.add(msg)
        chat.updated_at = utcnow()
        session.commit()
    limits.record(
        session, user, kind="generate", provider_id=provider.id, model=provider.model, success=bool(html), error="" if html else "No HTML in the answer",
        seconds=seconds, chat_id=chat.id, **_usage(usage),
    )
    return {"reply": reply, "revision": revision_json(revision) if revision else None}


@router.post("/analyze-brd")
def analyze(body: AnalyzeIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    with running.job(session, user, counted=True):
        return _analyze(body, request, user, session, settings)


def _analyze(body: AnalyzeIn, request: Request, user: User, session: Session, settings: Settings) -> dict:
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
        seconds=time.perf_counter() - start, **_usage(usage),
    )
    if data is None:
        raise HTTPException(502, "The model didn't answer with a screen list. Try again.")
    screens = [{"name": s} if isinstance(s, str) else s for s in as_list(data.get("screens"))]
    questions = [q.get("question") if isinstance(q, dict) else q for q in as_list(data.get("questions"))]
    return {"summary": str(data.get("summary") or ""), "screens": [s for s in screens if isinstance(s, dict)], "questions": [str(q) for q in questions if q]}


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


@router.post("/projects/clone")
def clone_project(body: CloneIn, user: User = Depends(current_user), session: Session = Depends(get_session)):
    """The Dart files of a Git repository. The app reads the design from them; no code is kept here."""
    with running.job(session, user, limited=False):
        session.commit()  # copying takes a while; don't hold the database meanwhile
        name, files = git_source.read(body.url, body.branch, body.token)
    return {"name": name, "files": files}


@router.get("/projects/{project_id}/profile")
def get_profile(project_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    _own_project(session, user, project_id)
    row = session.get(DesignProfileRow, project_id)
    return row.profile_json if row else {}


@router.put("/projects/{project_id}/profile")
def refresh_profile(project_id: str, body: ProfileIn, user: User = Depends(current_user), session: Session = Depends(get_session)):
    """The folder was read again. "Don't reuse" choices stay with their widgets."""
    p = _own_project(session, user, project_id)
    row = session.get(DesignProfileRow, project_id)
    if row is None:
        row = DesignProfileRow(project_id=project_id)
        session.add(row)
    chosen = {w.get("name"): w["reuse"] for w in (row.profile_json or {}).get("widgets") or [] if "reuse" in w}
    widgets = [{**w, "reuse": chosen.get(w.get("name"), w.get("reuse", True))} for w in body.profile.get("widgets") or []]
    row.profile_json = {**body.profile, "widgets": widgets}
    row.scanned_files = int(body.profile.get("scanned_files") or 0)
    p.widget_count = len(widgets)
    p.state_management = body.state_management
    session.commit()
    return project_json(p, session.scalar(select(func.count(Chat.id)).where(Chat.project_id == p.id, Chat.deleted_at.is_(None))) or 0)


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
