"""JSON shapes the Flutter app reads (snake_case, matching its fromJson)."""

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.models import AttachmentRow, Chat, LlmProviderRow, Message, Project, Revision, Style


def iso(dt):
    return dt.isoformat() if dt else None


def attachment_json(a: AttachmentRow) -> dict:
    return {"id": a.id, "name": a.file_name, "mime": a.mime, "size": a.size_bytes}


def revision_json(r: Revision) -> dict:
    return {
        "id": r.label,
        "note": r.note,
        "created_at": iso(r.created_at),
        "html": r.html,
        "model": r.model,
        "seconds": r.seconds,
        "alternative": r.is_alternative,
    }


def chat_json(session: Session, c: Chat, full: bool = True) -> dict:
    return chats_json(session, [c], full=full)[0]


def chats_json(session: Session, chats: list[Chat], full: bool = True, screens: bool = True) -> list[dict]:
    """The same few queries for any number of chats. Without [screens] the HTML
    stays in the database and only its size is sent; the app asks for one chat's
    screens when it shows them."""
    style_ids = {c.style_id for c in chats if c.style_id}
    styles = {s.id: s for s in session.scalars(select(Style).where(Style.id.in_(style_ids)))} if style_ids else {}
    out = {}
    for c in chats:
        out[c.id] = j = {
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
            st = styles.get(c.style_id)
            j["style_removed"] = st is None or st.deleted_at is not None
            j["style_name"] = st.name if st else ""
        if full:
            j["messages"], j["revisions"] = [], []
            if not screens:
                j["partial"] = True
    if not full:
        return list(out.values())
    ids = list(out)
    for part in (ids[i : i + 500] for i in range(0, len(ids), 500)):  # databases limit the values in one question
        atts: dict[str, list] = {}
        for a in session.scalars(select(AttachmentRow).join(Message, Message.id == AttachmentRow.message_id).where(Message.chat_id.in_(part))):
            atts.setdefault(a.message_id, []).append(attachment_json(a))
        for m in session.scalars(select(Message).where(Message.chat_id.in_(part)).order_by(Message.created_at, Message.id)):
            out[m.chat_id]["messages"].append(
                {"id": m.id, "sender": m.sender, "text": m.text, "revision": m.revision_id, "attachments": atts.get(m.id, []), "error": bool(m.error), "created_at": iso(m.created_at), "plan": m.plan_json}
            )
        revisions = select(Revision).where(Revision.chat_id.in_(part)).order_by(Revision.created_at, Revision.id)
        if screens:
            for r in session.scalars(revisions):
                out[r.chat_id]["revisions"].append(revision_json(r))
        else:
            for r in session.execute(revisions.with_only_columns(Revision.chat_id, Revision.label, Revision.note, Revision.created_at, Revision.model, Revision.seconds, Revision.is_alternative, func.length(Revision.html).label("size"))):
                out[r.chat_id]["revisions"].append({"id": r.label, "note": r.note, "created_at": iso(r.created_at), "size": r.size, "model": r.model, "seconds": r.seconds, "alternative": r.is_alternative})
    return list(out.values())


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


def provider_json(p: LlmProviderRow, editable: bool = True) -> dict:
    extra = {k: v for k, v in (p.settings_json or {}).items() if editable or k != "extra_headers"}  # headers can hold a secret
    return {**extra, "editable": editable, "personal": p.owner_id is not None, "id": p.id, "name": p.name, "kind": p.kind, "base_url": p.base_url, "model": p.model, "has_api_key": bool(p.api_key_encrypted)}


def style_json(s: Style, owner_name: str, use_count: int) -> dict:
    return {
        "id": s.id, "name": s.name, "description": s.description, "owner_id": s.owner_id, "owner_name": owner_name,
        "source_project_id": s.source_project_id, "profile": s.profile_json or {}, "version": s.version,
        "visibility": s.visibility, "is_official": s.is_official, "use_count": use_count,
        "created_at": iso(s.created_at), "updated_at": iso(s.updated_at),
    }
