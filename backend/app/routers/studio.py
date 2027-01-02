"""Chats, generation, SRS reading and reference projects — all scoped to the signed-in user."""

import base64
import io
import re
import threading
import time
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import func, select, update
from sqlalchemy.orm import Session

from app.config import Settings
from app.db import utcnow
from app.deps import current_user, get_session, get_settings
from app.models import AttachmentRow, Chat, DesignProfileRow, Message, Project, Revision, Style, User
from app.routers.llm import get_provider
from app.schemas.studio import AnalyzeIn, ChatIn, ChatPatch, CheckIn, CloneIn, FileIn, FlutterCodeIn, GenerateIn, PdfIn, PlanIn, ProfileIn, ProjectIn, ReadPartIn, ReferenceIn, RestoreIn, WidgetPatch
from app.serializers import chat_json, chats_json, project_json, revision_json
from app.services import design_check, design_kit, flutter_code, git_source, intake, limits, page_edits, running, srs_check
from app.services.llm_client import CUT_OFF, HTML_FOR_NOW, NO_ANSWER, NOT_CHANGED, NOT_THIS_CODE, ONLY_CODE, ONLY_HTML, PLAN_SYSTEM, READ_SYSTEM, SRS_SYSTEM, NoScreen, as_list, clean_plan, cut_off, design_text, doc_chars, extract_html, extract_json, one_screen, other_code, plan_text, system_prompt

router = APIRouter(prefix="/api", tags=["studio"])

DOC_CHARS = 200000  # of one file; how much the model gets is doc_chars
MAX_IMAGES = 3  # in one request; each takes about as much room as IMAGE_CHARS of text
IMAGE_CHARS = 4000
APPROVED = "Approved the plan. Build it."
MORE_PARTS = 8  # how often a cut-off answer is continued
CURRENT = "Current screen"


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
    for m in session.scalars(select(Message).where(Message.chat_id == c.id, Message.plan_json.is_not(None))):
        # A build that stopped halfway: screens made after [old] are gone from the page.
        if m.plan_json and m.plan_json.get("built") and m.plan_json.get("status") == "waiting":
            made = session.scalar(select(Revision.created_at).where(Revision.chat_id == c.id, Revision.label == m.plan_json.get("revision")))
            if made is None or old.created_at < made:
                m.plan_json = {**m.plan_json, "built": []}
    return revision_json(_add_revision(session, c, user, note=f"Restored REV {old.label}", html=old.html, model=old.model))


@router.post("/chats/{chat_id}/fix-design")
def fix_design(chat_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    """Puts the design's nearest values into the newest screen. No model is asked."""
    chat = _own_chat(session, user, chat_id)
    with running.job(session, user, chat_id=chat.id, limited=False):
        profile, name = _reference(session, chat)
        page = _newest(session, chat)
        issues = [i for i in design_check.check(page.html, profile) if i["near"]] if page else []
        if not issues:
            raise HTTPException(409, "There is nothing to replace: the design has no close value for what differs, or this chat follows no project.")
        html = design_check.fix(page.html, profile)
        values = "1 value" if len(issues) == 1 else f"{len(issues)} values"
        reply = _checked(f"Replaced {values} with the nearest {'one' if len(issues) == 1 else 'ones'} from {name}. Undo brings the old screen back.", html, profile, name)
        msg = Message(chat_id=chat.id, sender="ai", text=reply)
        revision = _add_revision(session, chat, user, msg, note=f"{values} from {name}"[:255], html=html, model="Design check", seconds=0.0)
        return {"reply": reply, "revision": revision_json(revision)}


@router.post("/chats/{chat_id}/check-requirements")
def check_requirements(chat_id: str, body: CheckIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    """Compares the newest screens with the files of this chat. Changes no screen
    and doesn't count as a generation."""
    chat = _own_chat(session, user, chat_id)
    with running.job(session, user, chat_id=chat.id, limited=False):
        return _check_requirements(body, request, chat, user, session, settings)


def _check_requirements(body: CheckIn, request: Request, chat: Chat, user: User, session: Session, settings: Settings) -> dict:
    page = _newest(session, chat)
    if page is None:
        raise HTTPException(409, "There is no screen to check yet.")
    sent = session.scalars(select(AttachmentRow).join(Message, Message.id == AttachmentRow.message_id).where(Message.chat_id == chat.id).order_by(AttachmentRow.created_at, AttachmentRow.id)).all()
    # The newest of each name. An HTML page is what was changed, not what was asked for.
    files = {a.file_name: text for a in sent if (text := srs_check.own_text(a.text_excerpt or "").strip()) and not a.file_name.lower().endswith((".html", ".htm"))}
    if not files:
        raise HTTPException(409, "This chat has no document to check against. Attach your SRS in a message first.")
    provider = get_provider(session, body.provider_id, user)
    room = doc_chars(provider)
    html = srs_check.page_for_model(page.html, room * 2 // 3)
    shown, made, label = srs_check.shown(page.html), srs_check.screens(page.html), page.label
    waiting = [(name, part) for name, text in files.items() for part in srs_check.parts(text, max(3000, room - len(html)))]
    running.show(kind="check")
    session.commit()  # see plan()

    found, left_out, failed, cut, usage, error = [], 0, [], False, _usage({}), None
    start = time.perf_counter()
    for name, part in waiting[: srs_check.MAX_PARTS]:
        messages = [{"role": "system", "content": srs_check.SYSTEM}, {"role": "user", "content": f"The prototype:\n```html\n{html}\n```\n\nThe document {name}:\n{part}"}]
        try:
            answer, used = _call(request, settings, provider, messages, 0.1)
        except running.Stopped as e:
            raise _error(e)
        except Exception as e:  # noqa: BLE001 — the other files are still worth checking
            error = e
            failed.append(name)
            continue
        usage = _add(usage, used)
        items, unfinished = srs_check.read(answer)
        if unfinished and not items:
            failed.append(name)
            continue
        cut = cut or unfinished
        good, wrong = srs_check.judge(items, part, shown, made)
        found += [(name, i) for i in good]
        left_out += wrong
    event = {"kind": "check", "provider_id": provider.id, "model": provider.model, "chat_id": chat.id, "seconds": time.perf_counter() - start}
    if not found:
        why = _why(error) if error else "The AI didn't send a list of requirements" + (" from your files" if left_out else "") + ". Try again, or choose another model."
        limits.record(session, user, success=False, error=why, **event, **usage)
        raise HTTPException(502, why)
    notes = []
    if cut:
        notes.append("The AI's list was cut off, so there may be more requirements.")
    if failed:
        notes.append(f"I couldn't check {', '.join(dict.fromkeys(failed))}. Check again to try once more.")
    if len(waiting) > srs_check.MAX_PARTS:
        notes.append(f"Your files are long: I checked the first {srs_check.MAX_PARTS} of {len(waiting)} parts.")
    reply = srs_check.report(label, found, left_out, notes, several=len(files) > 1)
    msg = _say(session, chat, reply)
    limits.record(session, user, success=True, **event, **usage)
    return {"message_id": msg.id, "reply": reply}


@router.post("/chats/{chat_id}/flutter-code")
def make_flutter_code(chat_id: str, body: FlutterCodeIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    """The Flutter code of a screen, made from its HTML. Changes no screen, isn't
    saved (the app keeps it) and doesn't count as a generation."""
    chat = _own_chat(session, user, chat_id)
    with running.job(session, user, chat_id=chat.id, limited=False):
        return _flutter_code(body, request, chat, user, session, settings)


def _flutter_code(body: FlutterCodeIn, request: Request, chat: Chat, user: User, session: Session, settings: Settings) -> dict:
    if body.revision:
        page = session.scalar(select(Revision).where(Revision.chat_id == chat.id, Revision.label == body.revision))
    else:
        page = _newest(session, chat)
    if page is None:
        raise HTTPException(409 if not body.revision else 404, "There is no screen to make Flutter code from yet." if not body.revision else f"REV {body.revision} wasn't found.")
    provider = get_provider(session, body.provider_id, user)
    temp = float(((provider.settings_json or {}).get("temperature") or {}).get("flutter", 0.1))
    messages = flutter_code.messages(page.html, page.label, doc_chars(provider))
    running.show(kind="flutter")
    session.commit()  # see plan()
    start = time.perf_counter()
    event = {"kind": "flutter", "provider_id": provider.id, "model": provider.model, "chat_id": chat.id}
    usage = _usage({})
    try:
        answer, used = _call(request, settings, provider, messages, temp)
        usage = _add(usage, used)
        for _ in range(MORE_PARTS):
            if not flutter_code.cut_off(answer):
                break
            so_far = page_edits.whole_lines(answer)
            more, used = _call(request, settings, provider, [*messages, {"role": "assistant", "content": so_far}, {"role": "user", "content": page_edits.GO_ON}], temp)
            usage = _add(usage, used)
            if not more.strip():
                break
            answer = page_edits.join(answer, more)
    except running.Stopped as e:
        raise _error(e)
    except Exception as e:  # noqa: BLE001 — the model or its server failed
        limits.record(session, user, success=False, error=_why(e), seconds=time.perf_counter() - start, **event, **usage)
        raise _error(e)
    code = flutter_code.extract(answer)
    seconds = time.perf_counter() - start
    if code is None:
        why = flutter_code.TOO_LONG if flutter_code.cut_off(answer) else flutter_code.NO_CODE
        limits.record(session, user, success=False, error=why, seconds=seconds, **event, **usage)
        raise HTTPException(502, why)
    limits.record(session, user, success=True, seconds=seconds, **event, **usage)
    return {"revision": page.label, "code": code, "file_name": flutter_code.file_name(chat.title or "screen", page.label), "model": provider.model, "seconds": seconds}


@router.get("/chats/{chat_id}/progress")
def progress(chat_id: str, seen: int = 0, user: User = Depends(current_user), session: Session = Depends(get_session)):
    """How far the work in this chat is. [seen]: how many finished screens the
    app shows already; only when there are more does the page come along."""
    c = _own_chat(session, user, chat_id)
    job = running.of(c.id)
    if job is None:
        return {"working": False}
    now = job.progress
    screens = now.get("screens") or []
    page = _newest(session, c) if sum(s["state"] == "done" for s in screens) > seen else None
    return {"working": True, "kind": now.get("kind", "plan"), "screens": screens, "revision": revision_json(page) if page else None}


@router.post("/chats/{chat_id}/stop")
def stop(chat_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    job = running.of(_own_chat(session, user, chat_id).id)
    if job is not None:
        job.stopped.set()
    return {"stopped": job is not None}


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
    return running.stoppable(lambda: fn(provider, messages, temperature))


def _whole_answer(request: Request, settings: Settings, provider, messages: list[dict], temperature: float) -> tuple[str, dict]:
    """Asks the model, and lets it go on when its answer was cut off."""
    answer, usage = _call(request, settings, provider, messages, temperature)
    usage = _usage(usage)
    for _ in range(MORE_PARTS):
        if not cut_off(answer):
            break
        so_far = page_edits.whole_lines(answer)
        try:
            more, used = _call(request, settings, provider, [*messages, {"role": "assistant", "content": so_far}, {"role": "user", "content": page_edits.GO_ON}], temperature)
        except running.Stopped:
            raise
        except Exception as e:  # noqa: BLE001 — usually: together it is too long for the model
            raise NoScreen(CUT_OFF) from e
        usage = _add(usage, used)
        if not more.strip():
            break
        answer = page_edits.join(answer, more)
    if cut_off(answer):
        raise NoScreen(CUT_OFF)
    if not answer.strip():
        raise NoScreen(NO_ANSWER)
    return answer, usage


def _screen_answer(request: Request, settings: Settings, provider, messages: list[dict], temperature: float) -> tuple[str, dict]:
    """[_whole_answer], and once more when the model wrote Flutter or other code
    instead of a screen."""
    answer, usage = _whole_answer(request, settings, provider, messages, temperature)
    if page_edits.has_blocks(answer) or not other_code(answer):
        return answer, usage
    # Its start is enough to go by; a long one would take the room of the answer.
    more = [{"role": "assistant", "content": answer[:2000]}, {"role": "user", "content": f"{NOT_THIS_CODE} {ONLY_HTML}"}]
    answer, used = _whole_answer(request, settings, provider, messages + more, temperature)
    if other_code(answer) and not page_edits.has_blocks(answer):
        raise NoScreen(ONLY_CODE)
    return answer, _add(usage, used)


def _add(a: dict, b: dict) -> dict:
    b = _usage(b)
    return {k: a[k] + b[k] for k in a}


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


def _shown_images(files: list[FileIn], provider) -> list[FileIn]:
    return [f for f in files if f.data_url and f.mime.startswith("image/")] if (provider.settings_json or {}).get("vision") else []


def _shares(text: str, files: list[FileIn], provider) -> list[int]:
    """How many letters of each file the model gets. A short file goes whole;
    the long ones share what is left, so none pushes another out."""
    # The text can hold the screen being changed, which takes room too.
    left = max(6000, doc_chars(provider) - IMAGE_CHARS * min(MAX_IMAGES, len(_shown_images(files, provider))) - len(text))
    shares = [0] * len(files)
    waiting = sorted((i for i, f in enumerate(files) if f.text), key=lambda i: len(files[i].text))
    for n, i in enumerate(waiting):
        shares[i] = min(len(files[i].text), left // (len(waiting) - n))
        left -= shares[i]
    return shares


def _too_long(text: str, files: list[FileIn], provider) -> list[dict]:
    """A note for the plan card when the model doesn't get all of a file."""
    cut = [f"the first {100 * n // len(f.text)}% of {f.name}" for f, n in zip(files, _shares(text, files, provider)) if f.text and n < len(f.text)]
    if not cut:
        return []
    return [{"title": "Too long to read whole", "text": f"The AI saw only {', '.join(cut)}. Send that file in a message of its own, or raise the context window in Settings → AI model if the model allows it."}]


def _attached_page(files: list[FileIn]) -> FileIn | None:
    """The one complete HTML page among the files: the page to change."""
    pages = []
    for f in files:
        start, end = re.search(r"<!DOCTYPE html|<html", f.text or "", re.IGNORECASE), (f.text or "").lower().rfind("</html>")
        if f.name.lower().endswith((".html", ".htm")) and start and end > 0:
            pages.append(FileIn(name=f.name, mime=f.mime, text=f.text[start.start() : end + len("</html>")]))
    return pages[0] if len(pages) == 1 else None


def _content(text: str, files: list[FileIn], provider) -> list | str:
    """The user turn: the documents, then [text], and screenshots when the model
    reads images. A small model follows best what it reads last."""
    docs = ""
    images = _shown_images(files, provider)
    if len(images) > MAX_IMAGES:
        docs += f"[{len(images)} pictures were attached; only the first {MAX_IMAGES} are shown here. The notes about the files describe the rest.]\n\n"
        images = images[:MAX_IMAGES]
    if images:
        docs += "Pictures shown, in this order: " + "; ".join(f.name for f in images) + "\n\n"
    for f, room in zip(files, _shares(text, files, provider)):
        if f.text:
            docs += f"--- {f.name} ---\n{f.text[:room]}"
            if len(f.text) > room:
                docs += "\n[The rest of this document was too long to include. Say so in the summary.]"
            docs += f"\n--- end of {f.name} ---\n\n"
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


def _edited(session: Session, chat: Chat, old: str, text: str) -> Message | None:
    """My last message, saying [text] instead of [old], without the answers to it.
    A screen that came of it stays in the list, but the next one starts from the
    one before. None when [old] was never saved."""
    rows = session.scalars(select(Message).where(Message.chat_id == chat.id).order_by(Message.created_at.desc(), Message.id.desc())).all()
    at = next((i for i, m in enumerate(rows) if m.sender == "user"), None)
    if at is None or rows[at].text != old:
        return None
    if old == APPROVED:
        raise HTTPException(409, "Only your last message can be changed, and not after a plan was built. Send a new message instead.")
    for m in rows[:at]:
        if m.revision_id:
            session.execute(update(Revision).where(Revision.chat_id == chat.id, Revision.label == m.revision_id).values(is_alternative=True))
        session.delete(m)
    rows[at].text = text
    session.flush()
    return rows[at]


def _sent_before(session: Session, settings: Settings, user: User, chat: Chat, body: PlanIn | GenerateIn, text: str) -> Message | None:
    """My message when this is the same one again (retry) or a changed one
    (edit), with its files in [body]. None when it is new."""
    if body.edit is None:
        mine = _failed_request(session, chat, text) if body.retry else None
        if mine and not body.files:  # the app doesn't keep files after a refresh
            body.files = _stored_files(session, settings, mine.id)
        return mine
    if (mine := _edited(session, chat, body.edit, text)) is None:
        return None
    kept = _stored_files(session, settings, mine.id)
    _save_files(session, settings, user, mine.id, body.files)
    body.files = _distinct(kept + body.files)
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


def _newest(session: Session, chat: Chat) -> Revision | None:
    return session.scalar(select(Revision).where(Revision.chat_id == chat.id, Revision.is_alternative.is_(False)).order_by(Revision.created_at.desc(), Revision.id.desc()))


def _said_before(session: Session, chat: Chat, now: Message | None) -> str:
    """The last messages, so that "no, darker" or "the same for the other one"
    makes sense. [now]: the message being answered."""
    rows = session.scalars(select(Message).where(Message.chat_id == chat.id, Message.error == "").order_by(Message.created_at.desc(), Message.id.desc()).limit(9)).all()
    lines = [f"{'User' if m.sender == 'user' else 'You'}: {m.text[:300]}" for m in reversed(rows) if m is not now and m.text.strip()][-8:]
    return "Earlier in this chat (done already; only to understand what they mean now):\n" + "\n".join(lines) + "\n\n" if lines else ""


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
    if not body.files and body.edit is None and intake.small_talk(body.prompt):
        reply = intake.small_talk_reply(body.prompt, _open_request(session, chat)[1] is not None)
        session.add(Message(chat_id=chat.id, sender="user", text=body.prompt))
        session.flush()
        return {"message_id": _say(session, chat, reply).id, "plan": None, "reply": reply, "steps": []}
    with running.job(session, user, chat_id=chat.id):  # it also checks the limit: no point planning what can't be built
        return _plan(body, request, chat, user, session, settings)


def _plan(body: PlanIn, request: Request, chat: Chat, user: User, session: Session, settings: Settings) -> dict:
    again = _sent_before(session, settings, user, chat, body, body.prompt)
    running.show(kind="plan")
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
    files = _distinct([f for m in asked for f in _stored_files(session, settings, m.id)] + body.files)
    page = None
    if (newest := _newest(session, chat)) is not None:
        page = FileIn(name=CURRENT, mime="text/html", text=newest.html)
        files = [page, *files]
    elif (page := _attached_page(files)) is not None:
        files = [page if f.name == page.name and f.text else f for f in files]
    if page:
        text += (
            f'\n\nThere is a screen already: "{page.name}" above. The message changes it or adds to it. Compare it with the documents. '
            'In "screens", list only what is new or changes, and start each purpose with "New:" or "Change:".'
        )
    if design := "\n".join(filter(None, [design_text(profile), design_kit.overview(profile)])):
        text += f"\n\nThe screens must follow the reference \"{project_name}\":\n{design}"
    text = f"{text}\n\nTheir latest message: {body.prompt}" if asked else f"{text}\n\nRequest: {body.prompt}"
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
        session.add(Message(chat_id=chat.id, sender="ai", text=_why(e), error=str(e)[:2000]))
        session.commit()
        limits.record(session, user, kind="plan", provider_id=provider.id, model=provider.model, success=False, error=str(e), seconds=time.perf_counter() - start, chat_id=chat.id)
        raise _error(e)
    seconds = time.perf_counter() - start
    data = extract_json(answer)
    if data and str(data.get("kind") or "ui").strip().lower() in ("unclear", "other"):
        reply = str(data.get("reply") or "").strip()
        reply = HTML_FOR_NOW if other_code(reply) else reply[:1500] or intake.UNCLEAR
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
    planned = clean_plan(data)
    documents = [f.name for f in files if f.text and f.name != CURRENT]
    if len(documents) > 1:  # say so when the model skipped one
        said = {f["name"].lower() for f in planned["files"]}
        planned["files"] += [{"name": n, "summary": "The AI didn't say anything about this file. Ask me about it before you start."} for n in documents if n.lower() not in said]
    else:
        planned["files"] = []
    planned = {**planned, "findings": [f.model_dump() for f in body.findings] + _too_long(text, files, provider), "user_message_id": user_msg.id, "request_ids": [m.id for m in asked] + [user_msg.id]}
    ai = Message(chat_id=chat.id, sender="ai", text=planned["summary"], plan_json=planned)
    session.add(ai)
    chat.updated_at = utcnow()
    session.commit()
    limits.record(session, user, kind="plan", provider_id=provider.id, model=provider.model, success=True, seconds=seconds, chat_id=chat.id, **_usage(usage))
    return {"message_id": ai.id, "plan": planned, "steps": [f"Read {len(body.files)} file{'' if len(body.files) == 1 else 's'}"] if body.files else []}


@router.post("/generate-ui")
def generate(body: GenerateIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session), settings: Settings = Depends(get_settings)):
    chat = _own_chat(session, user, body.chat_id)
    if not body.plan_message_id and not body.files and body.edit is None and intake.small_talk(body.prompt):
        session.add(Message(chat_id=chat.id, sender="user", text=body.prompt))
        session.flush()
        reply = intake.small_talk_reply(body.prompt)
        _say(session, chat, reply)
        return {"reply": reply, "revision": None}
    going_on = _plan_message(session, chat, body.plan_message_id).plan_json.get("counted", False) if body.plan_message_id else False
    with running.job(session, user, chat_id=chat.id, counted=not going_on, limited=not going_on):
        return _generate(body, request, chat, user, session, settings)


def _plan_message(session: Session, chat: Chat, message_id: str) -> Message:
    m = session.get(Message, message_id)
    if m is None or m.chat_id != chat.id or not m.plan_json:
        raise HTTPException(404, "That plan wasn't found.")
    return m


def _generate(body: GenerateIn, request: Request, chat: Chat, user: User, session: Session, settings: Settings) -> dict:
    provider = get_provider(session, body.provider_id, user)
    profile, project_name = _reference(session, chat)
    shown = body.prompt.strip() or (APPROVED if body.plan_message_id else "")
    running.show(kind="build")
    user_msg = _sent_before(session, settings, user, chat, body, shown)
    again = user_msg is not None
    files, text, plan_msg = body.files, body.prompt, None
    if body.plan_message_id:
        plan_msg = _plan_message(session, chat, body.plan_message_id)
        if plan_msg.plan_json.get("status") == "approved":
            raise HTTPException(409, "This plan was already built.")
        agreed = {**plan_msg.plan_json, "answers": [a[:500] for a in body.answers]}
        ids = agreed.get("request_ids") or [agreed.get("user_message_id") or ""]
        originals = [m for m in (session.get(Message, i) for i in ids) if m is not None]
        files = _distinct([f for m in originals for f in _stored_files(session, settings, m.id)])
        said = "\n\n".join(x for x in [*dict.fromkeys(m.text for m in originals), body.prompt] if x.strip())
        text = "\n\n".join(x for x in [*dict.fromkeys(m.text for m in originals), plan_text(agreed), body.prompt] if x.strip())
        plan_msg.plan_json = {**agreed, "status": "approved"}

    asked = text
    page = None  # what is being changed
    if (newest := _newest(session, chat)) is not None:
        page = newest.html
        if not plan_msg:
            text = f"{_said_before(session, chat, user_msg)}Do this now: {text}"
    elif (attached := _attached_page(files)) is not None:
        page = attached.text
        files = [f for f in files if f.name != attached.name or not f.text]
    if page:
        text = _with_page(page, text)
    text = _with_kit(profile, asked, provider, text)
    if page is None:
        text += f"\n\n{ONLY_HTML}"
    messages = [{"role": "system", "content": system_prompt(profile, project_name, change=page is not None)}, {"role": "user", "content": _content(text, files, provider)}]

    if not again:
        user_msg = Message(chat_id=chat.id, sender="user", text=shown)
        session.add(user_msg)
        session.flush()
        if not plan_msg:
            _save_files(session, settings, user, user_msg.id, body.files)
    session.commit()  # see plan(): never hold the database while the model works

    temp = float(((provider.settings_json or {}).get("temperature") or {}).get("html", 0.15))
    if plan_msg and len(plan_msg.plan_json.get("screens") or []) > 1:
        return _build_screens(request, chat, user, session, settings, provider, plan_msg, said, files, page, profile, project_name, temp)
    start = time.perf_counter()
    usage: dict = {}
    try:
        answer, usage = _screen_answer(request, settings, provider, messages, temp)
        html, note = _read_screen(page, answer)
        if page is not None:
            html, note, usage = _really_changed(page, asked, answer, html, note, usage, lambda more: _screen_answer(request, settings, provider, messages + more, temp))
    except Exception as e:  # noqa: BLE001 — shown to the user, recorded for admins
        seconds = time.perf_counter() - start
        shown_error = _why(e)
        if plan_msg:  # let them approve again
            plan_msg.plan_json = {**plan_msg.plan_json, "status": "waiting"}
        session.add(Message(chat_id=chat.id, sender="ai", text=shown_error, error=str(e)[:2000]))
        chat.updated_at = utcnow()
        session.commit()
        limits.record(session, user, kind="generate", provider_id=provider.id, model=provider.model, success=False, error=str(e), seconds=seconds, chat_id=chat.id, **_usage(usage))
        raise _error(e)
    seconds = time.perf_counter() - start

    reply = _checked(note or "Done.", html, profile, project_name) if html else note or answer[:4000]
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


def _why(e: Exception) -> str:
    return str(e) if isinstance(e, (NoScreen, running.Stopped)) else f"The model failed: {e}"


def _error(e: Exception, text: str = "") -> HTTPException:
    return HTTPException(409 if isinstance(e, running.Stopped) else 502, text or _why(e))


def _with_kit(profile: dict | None, about: str, provider, text: str) -> str:
    """The parts of the design kit this screen needs, before the request."""
    kit = design_kit.for_build(profile, about, min(24000, doc_chars(provider) // 3))
    return f"{kit}\n\n{text}" if kit else text


def _checked(reply: str, html: str, profile: dict | None, project_name: str | None) -> str:
    report = design_check.report(html, profile, project_name)
    return f"{reply}\n\n{report}" if report else reply


def _with_page(page: str, text: str) -> str:
    return f"Current prototype (change it as asked, keep the rest):\n```html\n{page}\n```\n\n{text}"


def _for_screen(files: list[FileIn], source: str) -> list[FileIn]:
    """Only the files a screen comes from, so that its own rules get all the
    room; everything when that isn't clear. Pictures that belong to no document stay."""
    source = source.lower()

    def named(name: str) -> bool:
        name = name.lower()
        stem = name.rsplit(".", 1)[0]
        return name in source or re.search(rf"(?<!\w){re.escape(stem)}(?!\w)", source) is not None

    documents = [f for f in files if f.text]
    mine = [f for f in documents if named(f.name)] if source.strip() else []
    if not mine:
        return files
    others = [f for f in documents if f not in mine]
    return [f for f in files if f not in others and not (not f.text and any(f.name.startswith(o.name) for o in others))]


def _build_screens(request, chat: Chat, user: User, session: Session, settings: Settings, provider, plan_msg: Message, said: str, files: list[FileIn], page: str | None, profile, project_name, temp: float) -> dict:
    """Builds the plan's screens one by one into one page. Each finished screen is
    saved at once; when one fails, the next try goes on from there."""
    screens = plan_msg.plan_json["screens"]
    names = [s["name"] for s in screens]
    built = [i for i in plan_msg.plan_json.get("built") or [] if i < len(screens)]
    start, usage, revision, error = time.perf_counter(), _usage({}), None, None
    for i, s in enumerate(screens):
        if i in built:
            continue
        running.show(kind="build", screens=[{"name": n, "state": "done" if k in built else "building" if k == i else "waiting"} for k, n in enumerate(names)])
        text = f"{said}\n\n{one_screen(plan_msg.plan_json, i, built)}"
        text = _with_page(page, text) if page is not None else text
        text = _with_kit(profile, f"{s['name']} {s['purpose']}", provider, text)
        if page is None:
            text += f"\n\n{ONLY_HTML}"
        messages = [
            {"role": "system", "content": system_prompt(profile, project_name, change=page is not None)},
            {"role": "user", "content": _content(text, _for_screen(files, s.get("from") or ""), provider)},
        ]
        try:
            answer, used = _screen_answer(request, settings, provider, messages, temp)
            usage = _add(usage, used)
            html, note = _read_screen(page, answer)
            if page is not None:
                task = f"Add or change the screen {s['name']}: {s['purpose']}".replace("?", ".")
                html, note, usage = _really_changed(page, task, answer, html, note, usage, lambda more, m=messages: _screen_answer(request, settings, provider, m + more, temp))
            if not html:
                raise NoScreen(f"The AI answered without a screen: {note[:600]}")
        except Exception as e:  # noqa: BLE001 — shown to the user, recorded for admins
            error = e
            break
        page, built = html, [*built, i]
        fields = {"html": html, "note": f"{len(built)} of {len(screens)} screens: {', '.join(names[k] for k in built)}"[:255], "seconds": round(time.perf_counter() - start, 1)}
        if revision is None:
            revision = _add_revision(session, chat, user, model=provider.model, **fields)
        else:
            for k, v in fields.items():
                setattr(revision, k, v)
        plan_msg.plan_json = {**plan_msg.plan_json, "built": built, "revision": revision.label}
        session.commit()

    seconds = time.perf_counter() - start
    event = {"provider_id": provider.id, "model": provider.model, "chat_id": chat.id}
    if revision is not None:  # one build is one use, also when it takes several tries
        kind = "screens" if plan_msg.plan_json.get("counted") else "generate"
        plan_msg.plan_json = {**plan_msg.plan_json, "counted": True}
        limits.record(session, user, kind=kind, success=True, seconds=seconds, **event, **usage)
    if error is not None:
        text = _why(error)
        if built:
            left = next(n for k, n in enumerate(names) if k not in built)
            text = f"{text.rstrip('.')}. {len(built)} of {len(names)} screens are ready and saved. Resend goes on with {left}."
        plan_msg.plan_json = {**plan_msg.plan_json, "status": "waiting"}
        session.add(Message(chat_id=chat.id, sender="ai", text=text, error=str(error)[:2000]))
        chat.updated_at = utcnow()
        session.commit()
        limits.record(session, user, kind="generate", success=False, error=str(error), seconds=seconds, **event)
        raise _error(error, text)
    reply = f"All {len(names)} screens are ready in one prototype: {', '.join(names)}. Click through them in the preview, and tell me what to change."
    revision = revision or _newest(session, chat)  # all were ready, but a restart came before I could say so
    reply = _checked(reply, revision.html, profile, project_name)
    session.add(Message(chat_id=chat.id, sender="ai", text=reply, revision_id=revision.label))
    chat.updated_at = utcnow()
    session.commit()
    return {"reply": reply, "revision": revision_json(revision)}


def _read_screen(page: str | None, answer: str) -> tuple[str | None, str]:
    if page is not None and page_edits.has_blocks(answer):
        return page_edits.apply(page, answer)[0], page_edits.note(answer)
    return extract_html(answer)


def _really_changed(page: str, asked: str, answer: str, html: str | None, note: str, usage: dict, ask) -> tuple[str | None, str, dict]:
    """Checks that the page is different now. If not, or if a change found no
    place, the model gets one more try. Never says "done" when nothing changed."""
    missed = page_edits.apply(page, answer)[1]
    unchanged = page_edits.same(html, page) if html is not None else page_edits.only_claims(asked, answer)
    if missed:
        why = "These SEARCH lines are not in the current prototype exactly once, so nothing was changed there:\n\n" + "\n\n".join(m[:1500] or "(empty)" for m in missed)
        why += "\n\nSend only these changes again. Copy the SEARCH lines from the prototype letter by letter."
    elif unchanged:
        why = f"Nothing on the page changed. Make the change now and send the blocks. They asked: {asked[-3000:]}"
    else:
        return html, note, usage
    try:
        again, used = ask([{"role": "assistant", "content": answer}, {"role": "user", "content": why}])
    except Exception:  # noqa: BLE001 — what did change is still worth having
        if html is None or unchanged or page_edits.same(html, page):
            raise
    else:
        usage = _add(usage, used)
        second, said = _read_screen(html or page, again)
        if second is not None:
            missed = page_edits.apply(html or page, again)[1]
            html, note = second, said or note
        elif html is None:
            note = said  # in words again: a reason or a question
    if page_edits.same(html, page) if html is not None else page_edits.only_claims(asked, note):
        raise NoScreen(NOT_CHANGED)
    if html is not None and missed:
        parts = "1 part of the change" if len(missed) == 1 else f"{len(missed)} parts of the change"
        note = f"{note}\n\n{parts} found no clear place on the page and was left out. Look at the screen and ask again for what is missing.".strip()
    return html, note, usage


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
