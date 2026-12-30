"""Collaboration: shared styles, shared chats (view / comment / fork) and comments.

Design: docs/superpowers/specs/2026-12-11-collaboration-design.md
"""

import hashlib

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import func, or_, select
from sqlalchemy.orm import Session

from app.db import utcnow
from app.deps import client_ip, current_user, get_session, require_admin
from app.models import AuditLog, Chat, ChatShare, Comment, DesignProfileRow, Message, Project, Revision, Style, User
from app.schemas.studio import ApprovalIn, CommentIn, ForkIn, OfficialIn, ShareIn, StyleIn, StylePatch
from app.serializers import chat_json, iso, style_json
from app.services import audit
from app.services.auth import ADMIN_ROLES
from app.services.security import normalize_email

router = APIRouter(prefix="/api", tags=["collaboration"])

STYLE_404 = "That style wasn't found."
CHAT_404 = "That chat wasn't found."


# ------------------------------------------------------------------ helpers


def _use_counts(session: Session, ids: list[str]) -> dict[str, int]:
    if not ids:
        return {}
    rows = session.execute(
        select(Chat.style_id, func.count(Chat.id)).where(Chat.style_id.in_(ids), Chat.deleted_at.is_(None)).group_by(Chat.style_id)
    ).all()
    return dict(rows)


def _out(session: Session, s: Style) -> dict:
    owner = session.get(User, s.owner_id)
    return style_json(s, owner.name if owner else "", _use_counts(session, [s.id]).get(s.id, 0))


def visible_style(session: Session, user: User, style_id: str) -> Style:
    s = session.get(Style, style_id)
    if s is None or s.deleted_at is not None or (s.owner_id != user.id and s.visibility != "everyone"):
        raise HTTPException(404, STYLE_404)
    return s


def _own_style(session: Session, user: User, style_id: str) -> Style:
    s = session.get(Style, style_id)
    if s is None or s.deleted_at is not None or s.owner_id != user.id:
        raise HTTPException(404, STYLE_404)
    return s


def chat_access(session: Session, user: User, chat_id: str) -> tuple[Chat, str]:
    """Returns the chat and 'owner' | 'comment' | 'view', or 404."""
    c = session.get(Chat, chat_id)
    if c is None or c.deleted_at is not None:
        raise HTTPException(404, CHAT_404)
    if c.user_id == user.id:
        return c, "owner"
    share = session.scalar(select(ChatShare).where(ChatShare.chat_id == c.id, ChatShare.user_id == user.id, ChatShare.revoked_at.is_(None)))
    if share is None:
        raise HTTPException(404, CHAT_404)
    return c, share.permission


def _own_chat(session: Session, user: User, chat_id: str) -> Chat:
    c, perm = chat_access(session, user, chat_id)
    if perm != "owner":
        raise HTTPException(404, CHAT_404)
    return c


# ------------------------------------------------------------------- styles


@router.get("/styles")
def list_styles(user: User = Depends(current_user), session: Session = Depends(get_session)):
    rows = session.scalars(
        select(Style)
        .where(Style.deleted_at.is_(None), or_(Style.owner_id == user.id, Style.visibility == "everyone"))
        .order_by(Style.is_official.desc(), Style.updated_at.desc())
    ).all()
    counts = _use_counts(session, [s.id for s in rows])
    owners = {u.id: u.name for u in session.scalars(select(User).where(User.id.in_({s.owner_id for s in rows})))} if rows else {}
    return {"styles": [style_json(s, owners.get(s.owner_id, ""), counts.get(s.id, 0)) for s in rows]}


@router.post("/styles")
def create_style(body: StyleIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    profile = body.profile or {}
    if body.source_project_id:
        p = session.get(Project, body.source_project_id)
        if p is None or p.owner_id != user.id or p.deleted_at is not None:
            raise HTTPException(404, "That project wasn't found.")
        row = session.get(DesignProfileRow, p.id)
        # Colleagues get the look, not where the code is.
        profile = {k: v for k, v in (row.profile_json if row else {}).items() if not k.startswith("git_")}
    s = Style(owner_id=user.id, name=body.name.strip(), description=body.description.strip(), source_project_id=body.source_project_id, profile_json=profile, visibility=body.visibility)
    session.add(s)
    session.flush()
    audit.log(session, user, "style.publish", "style", s.id, after={"name": s.name, "visibility": s.visibility}, ip=client_ip(request))
    session.commit()
    return _out(session, s)


@router.patch("/styles/{style_id}")
def edit_style(style_id: str, body: StylePatch, user: User = Depends(current_user), session: Session = Depends(get_session)):
    s = _own_style(session, user, style_id)
    if body.name is not None:
        s.name = body.name.strip()
    if body.description is not None:
        s.description = body.description.strip()
    if body.visibility is not None:
        s.visibility = body.visibility
    if body.profile is not None and body.profile != s.profile_json:
        s.profile_json = body.profile
        s.version += 1
    session.commit()
    return _out(session, s)


@router.delete("/styles/{style_id}", status_code=204)
def delete_style(style_id: str, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    s = session.get(Style, style_id)
    if s is None or s.deleted_at is not None or (s.owner_id != user.id and user.role not in ADMIN_ROLES):
        raise HTTPException(404, STYLE_404)
    s.deleted_at = utcnow()
    audit.log(session, user, "style.delete", "style", s.id, before={"name": s.name}, ip=client_ip(request))
    session.commit()
    return Response(status_code=204)


@router.put("/admin/styles/{style_id}/official")
def set_official(style_id: str, body: OfficialIn, request: Request, admin: User = Depends(require_admin), session: Session = Depends(get_session)):
    s = session.get(Style, style_id)
    if s is None or s.deleted_at is not None or (s.visibility != "everyone" and body.official):
        raise HTTPException(404 if s is None or s.deleted_at else 422, STYLE_404 if s is None or s.deleted_at else "Only a style shared with everyone can be official.")
    before = s.is_official
    s.is_official = body.official
    audit.log(session, admin, "style.official", "style", s.id, before={"official": before}, after={"official": body.official}, ip=client_ip(request))
    session.commit()
    return _out(session, s)


# ------------------------------------------------------------------- shares


def _share_json(session: Session, sh: ChatShare) -> dict:
    u = session.get(User, sh.user_id)
    return {"id": sh.id, "user_id": sh.user_id, "email": u.email if u else "", "name": u.name if u else "", "permission": sh.permission, "created_at": iso(sh.created_at)}


@router.get("/chats/{chat_id}/shares")
def list_shares(chat_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    c = _own_chat(session, user, chat_id)
    rows = session.scalars(select(ChatShare).where(ChatShare.chat_id == c.id, ChatShare.revoked_at.is_(None)).order_by(ChatShare.created_at)).all()
    return {"shares": [_share_json(session, r) for r in rows]}


@router.post("/chats/{chat_id}/shares")
def share_chat(chat_id: str, body: ShareIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    c = _own_chat(session, user, chat_id)
    email = normalize_email(body.email)
    if email == user.email:
        raise HTTPException(422, "You already own this chat.")
    target = session.scalar(select(User).where(User.email == email, User.status == "active", User.deleted_at.is_(None)))
    if target is None:
        raise HTTPException(404, "No active account uses that email.")
    sh = session.scalar(select(ChatShare).where(ChatShare.chat_id == c.id, ChatShare.user_id == target.id, ChatShare.revoked_at.is_(None)))
    if sh is None:
        sh = ChatShare(chat_id=c.id, user_id=target.id, permission=body.permission, created_by=user.id)
        session.add(sh)
    else:
        sh.permission = body.permission
    session.flush()
    audit.log(session, user, "chat.share", "chat", c.id, after={"with": email, "permission": body.permission}, ip=client_ip(request))
    session.commit()
    return _share_json(session, sh)


@router.delete("/shares/{share_id}", status_code=204)
def unshare(share_id: str, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    sh = session.get(ChatShare, share_id)
    if sh is None or sh.revoked_at is not None:
        raise HTTPException(404, "That share wasn't found.")
    c = _own_chat(session, user, sh.chat_id)
    sh.revoked_at = utcnow()
    target = session.get(User, sh.user_id)
    audit.log(session, user, "chat.unshare", "chat", c.id, before={"with": target.email if target else ""}, ip=client_ip(request))
    session.commit()
    return Response(status_code=204)


@router.get("/shared-with-me")
def shared_with_me(user: User = Depends(current_user), session: Session = Depends(get_session)):
    rows = session.execute(
        select(Chat, ChatShare, User)
        .join(ChatShare, ChatShare.chat_id == Chat.id)
        .join(User, User.id == Chat.user_id)
        .where(ChatShare.user_id == user.id, ChatShare.revoked_at.is_(None), Chat.deleted_at.is_(None))
        .order_by(Chat.updated_at.desc())
    ).all()
    out = []
    for c, sh, owner in rows:
        last = session.scalar(select(Revision).where(Revision.chat_id == c.id).order_by(Revision.created_at.desc(), Revision.id.desc()))
        out.append({**chat_json(session, c, full=False), "permission": sh.permission, "owner_name": owner.name, "owner_email": owner.email,
                    "current": last.label if last else None})
    return {"chats": out}


@router.get("/shared/{chat_id}")
def shared_chat(chat_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    c, perm = chat_access(session, user, chat_id)
    owner = session.get(User, c.user_id)
    return {**chat_json(session, c), "permission": perm, "owner_name": owner.name if owner else ""}


@router.post("/chats/{chat_id}/fork")
def fork_chat(chat_id: str, body: ForkIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    c, _ = chat_access(session, user, chat_id)
    revs = session.scalars(select(Revision).where(Revision.chat_id == c.id).order_by(Revision.created_at, Revision.id)).all()
    rev = next((r for r in revs if r.label == body.revision), None) if body.revision else (revs[-1] if revs else None)
    if rev is None:
        raise HTTPException(422, "There is no screen to fork yet." if not revs else "That revision wasn't found.")
    style_id = c.style_id
    if style_id:
        st = session.get(Style, style_id)
        if st is None or st.deleted_at is not None or (st.owner_id != user.id and st.visibility != "everyone"):
            style_id = None
    owner = session.get(User, c.user_id)
    new = Chat(user_id=user.id, style_id=style_id, title=f"{c.title} (copy)"[:200], input_kind=c.input_kind)
    session.add(new)
    session.flush()
    session.add(Revision(chat_id=new.id, label="A", note=f"Forked from {owner.name if owner else 'a colleague'}'s revision {rev.label}", html=rev.html, model=rev.model, seconds=rev.seconds, created_by=user.id))
    session.add(Message(chat_id=new.id, sender="ai", text=f"Copied from “{c.title}”, revision {rev.label}. Ask for changes to make it yours.", revision_id="A"))
    audit.log(session, user, "chat.fork", "chat", c.id, after={"new_chat": new.id, "revision": rev.label}, ip=client_ip(request))
    session.commit()
    return chat_json(session, new)


# ---------------------------------------------------------------- approvals
# Kept in the audit log: nobody can change it there, and it needs no new table.


def _seal(r: Revision) -> str:
    """Screens can still be added to a revision; then it is not what was approved."""
    return hashlib.sha256(r.html.encode()).hexdigest()


def _approvals(session: Session, chat: Chat, user: User) -> list[dict]:
    rows = session.execute(
        select(AuditLog, User)
        .join(User, User.id == AuditLog.actor_id)
        .where(AuditLog.action.in_(("chat.approve", "chat.unapprove")), AuditLog.target_id == chat.id)
        .order_by(AuditLog.created_at)
    ).all()
    last = {(a.actor_id, (a.after_json or {}).get("revision")): (a, u) for a, u in rows}
    if not last:
        return []
    now = {r.label: _seal(r) for r in session.scalars(select(Revision).where(Revision.chat_id == chat.id, Revision.label.in_([label for _, label in last])))}
    return [
        {"revision": label, "name": u.name, "mine": u.id == user.id, "at": iso(a.created_at)}
        for (_, label), (a, u) in last.items()
        if a.action == "chat.approve" and a.after_json.get("seal") == now.get(label)
    ]


@router.get("/chats/{chat_id}/approvals")
def list_approvals(chat_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    c, _ = chat_access(session, user, chat_id)
    return {"approvals": _approvals(session, c, user)}


@router.post("/chats/{chat_id}/approvals")
def approve(chat_id: str, body: ApprovalIn, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    c, perm = chat_access(session, user, chat_id)
    if perm == "view":
        raise HTTPException(403, "You can view this chat but not approve its screens.")
    r = session.scalar(select(Revision).where(Revision.chat_id == c.id, Revision.label == body.revision))
    if r is None:
        raise HTTPException(404, "That revision wasn't found.")
    mine = any(a["mine"] and a["revision"] == r.label for a in _approvals(session, c, user))
    if mine != body.approved:
        audit.log(session, user, "chat.approve" if body.approved else "chat.unapprove", "chat", c.id, after={"revision": r.label, "seal": _seal(r)}, ip=client_ip(request))
        session.commit()
    return {"approvals": _approvals(session, c, user)}


# ----------------------------------------------------------------- comments


def _comment_json(session: Session, cm: Comment) -> dict:
    a = session.get(User, cm.author_id)
    return {
        "id": cm.id, "chat_id": cm.chat_id, "revision": cm.revision, "parent_id": cm.parent_id, "author_id": cm.author_id,
        "author_name": a.name if a else "", "author_email": a.email if a else "", "body": cm.body, "x": cm.x, "y": cm.y,
        "resolved": cm.resolved_at is not None, "created_at": iso(cm.created_at),
    }


@router.get("/chats/{chat_id}/comments")
def list_comments(chat_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    c, _ = chat_access(session, user, chat_id)
    rows = session.scalars(select(Comment).where(Comment.chat_id == c.id, Comment.deleted_at.is_(None)).order_by(Comment.created_at, Comment.id)).all()
    return {"comments": [_comment_json(session, r) for r in rows]}


@router.post("/chats/{chat_id}/comments")
def add_comment(chat_id: str, body: CommentIn, user: User = Depends(current_user), session: Session = Depends(get_session)):
    c, perm = chat_access(session, user, chat_id)
    if perm == "view":
        raise HTTPException(403, "You can view this chat but not comment on it.")
    text = body.body.strip()
    if not text:
        raise HTTPException(422, "Write something first.")
    if body.parent_id:
        parent = session.get(Comment, body.parent_id)
        if parent is None or parent.chat_id != c.id or parent.deleted_at is not None:
            raise HTTPException(404, "That comment wasn't found.")
    cm = Comment(chat_id=c.id, revision=body.revision, parent_id=body.parent_id, author_id=user.id, body=text, x=body.x, y=body.y)
    session.add(cm)
    session.commit()
    return _comment_json(session, cm)


def _comment_for(session: Session, user: User, comment_id: str) -> tuple[Comment, Chat]:
    cm = session.get(Comment, comment_id)
    if cm is None or cm.deleted_at is not None:
        raise HTTPException(404, "That comment wasn't found.")
    c, _ = chat_access(session, user, cm.chat_id)
    return cm, c


def _set_resolved(comment_id: str, resolved: bool, user: User, session: Session) -> dict:
    cm, c = _comment_for(session, user, comment_id)
    if user.id not in (c.user_id, cm.author_id):
        raise HTTPException(403, "Only the chat owner or the comment's author can do this.")
    cm.resolved_at, cm.resolved_by = (utcnow(), user.id) if resolved else (None, None)
    session.commit()
    return _comment_json(session, cm)


@router.post("/comments/{comment_id}/resolve")
def resolve(comment_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    return _set_resolved(comment_id, True, user, session)


@router.post("/comments/{comment_id}/reopen")
def reopen(comment_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    return _set_resolved(comment_id, False, user, session)


@router.delete("/comments/{comment_id}", status_code=204)
def delete_comment(comment_id: str, user: User = Depends(current_user), session: Session = Depends(get_session)):
    cm, _ = _comment_for(session, user, comment_id)
    if cm.author_id != user.id:
        raise HTTPException(403, "Only the author can delete a comment.")
    cm.deleted_at = utcnow()
    session.commit()
    return Response(status_code=204)
