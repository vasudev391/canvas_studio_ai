"""JSON shapes the Flutter app reads (snake_case, matching its fromJson)."""

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import AttachmentRow, Chat, LlmProviderRow, Message, Project, Revision, Style
from app.services import html_files


def iso(dt):
    return dt.isoformat() if dt else None


def attachment_json(a: AttachmentRow) -> dict:
    return {"id": a.id, "name": a.file_name, "mime": a.mime, "size": a.size_bytes}


def file_urls(r: Revision) -> dict:
    """Guarded links to the revision's HTML file: open in a sandboxed frame, or save it."""
    return {
        "revision_id": r.id,
        "view_url": f"/api/revisions/{r.id}/html",
        "download_url": f"/api/revisions/{r.id}/download",
    }


def revision_json(r: Revision) -> dict:
    return {
        "id": r.label,
        "note": r.note,
        "created_at": iso(r.created_at),
        "html": html_files.read(r),
        **file_urls(r),
        "model": r.model,
        "seconds": r.seconds,
        "alternative": r.is_alternative,
    }


def chat_json(session: Session, c: Chat, full: bool = True) -> dict:
    out = {
        "id": c.id,
        "title": c.title,
        "project_id": c.project_id,
        "input": c.input_kind,
        "updated_at": iso(c.updated_at),
        "archived": c.archived,
        "user_id": c.user_id,
        "style_id": c.style_id,
    }
    if c.style_id:
        st = session.get(Style, c.style_id)
        out["style_removed"] = st is None or st.deleted_at is not None
        out["style_name"] = st.name if st else ""
    if not full:
        return out
    msgs = session.scalars(select(Message).where(Message.chat_id == c.id).order_by(Message.created_at, Message.id)).all()
    atts: dict[str, list] = {}
    if msgs:
        for a in session.scalars(select(AttachmentRow).where(AttachmentRow.message_id.in_([m.id for m in msgs]))):
            atts.setdefault(a.message_id, []).append(attachment_json(a))
    revs = session.scalars(select(Revision).where(Revision.chat_id == c.id).order_by(Revision.created_at, Revision.id)).all()
    out["messages"] = [
        {"id": m.id, "sender": m.sender, "text": m.text, "revision": m.revision_id, "attachments": atts.get(m.id, []), "error": bool(m.error), "created_at": iso(m.created_at), "plan": m.plan_json}
        for m in msgs
    ]
    out["revisions"] = [revision_json(r) for r in revs]
    return out


def project_json(p: Project, chat_count: int = 0) -> dict:
    return {
        "id": p.id,
        "name": p.name,
        "path": "",
        "flutter_version": "—",
        "state_management": p.state_management or "—",
        "widget_count": p.widget_count,
        "chat_count": chat_count,
        "status": "analysed",
        "progress": 1,
        "owner_id": p.owner_id,
        "created_at": iso(p.created_at),
    }


PROVIDER_FIELDS = ("name", "kind", "base_url", "model")


def provider_json(p: LlmProviderRow) -> dict:
    return {**(p.settings_json or {}), "id": p.id, "name": p.name, "kind": p.kind, "base_url": p.base_url, "model": p.model, "has_api_key": bool(p.api_key_encrypted)}


def style_json(s: Style, owner_name: str, use_count: int) -> dict:
    return {
        "id": s.id, "name": s.name, "description": s.description, "owner_id": s.owner_id, "owner_name": owner_name,
        "source_project_id": s.source_project_id, "profile": s.profile_json or {}, "version": s.version,
        "visibility": s.visibility, "is_official": s.is_official, "use_count": use_count,
        "created_at": iso(s.created_at), "updated_at": iso(s.updated_at),
    }
