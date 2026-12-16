"""Guarded access to generated HTML files.

Who can read a revision's file: the chat's owner, people it is shared with (any
permission), and admins (logged in the audit trail). Anyone else gets 404, so ids
can't be probed. The web app's preview frame loads view_url with the session cookie;
the Flutter app sends its bearer token.
"""

import io
import re
import zipfile

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.deps import client_ip, current_user, get_session
from app.models import Chat, Revision, User
from app.routers.collab import chat_access
from app.services import audit, html_files
from app.services.auth import ADMIN_ROLES

router = APIRouter(prefix="/api", tags=["files"])

REV_404 = "That screen wasn't found."

# The file is shown as its own document. These headers stop it from acting as this
# site even if someone opens the URL directly: the CSP sandbox gives it an opaque
# origin (no cookies, no same-origin calls back to the API), and the rest stop
# sniffing, caching on shared machines and leaking the URL.
_VIEW_HEADERS = {
    "Content-Security-Policy": "sandbox allow-scripts allow-forms allow-popups allow-modals",
    "X-Content-Type-Options": "nosniff",
    "Cache-Control": "private, no-store",
    "Referrer-Policy": "no-referrer",
    "Cross-Origin-Resource-Policy": "same-origin",
}


def _slug(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")[:60] or "screen"


def _chat_for_reader(session: Session, user: User, chat_id: str, request: Request) -> Chat:
    """The chat if [user] may read it; admins reading someone else's chat are audited."""
    try:
        chat, _ = chat_access(session, user, chat_id)
        return chat
    except HTTPException:
        if user.role not in ADMIN_ROLES:
            raise
    chat = session.get(Chat, chat_id)
    if chat is None or chat.deleted_at is not None:
        raise HTTPException(404, REV_404)
    audit.log(session, user, "file.admin_read", "chat", chat.id, ip=client_ip(request))
    session.commit()
    return chat


def _readable_revision(session: Session, user: User, revision_id: str, request: Request) -> tuple[Revision, Chat]:
    rev = session.get(Revision, revision_id)
    if rev is None:
        raise HTTPException(404, REV_404)
    try:
        chat = _chat_for_reader(session, user, rev.chat_id, request)
    except HTTPException:
        raise HTTPException(404, REV_404) from None
    return rev, chat


def _html_bytes(rev: Revision) -> bytes:
    path = html_files.path_for(rev)
    if path is not None:
        return path.read_bytes()
    if rev.html:
        return rev.html.encode("utf-8")
    raise HTTPException(404, REV_404)


@router.get("/revisions/{revision_id}/html")
def view_revision(revision_id: str, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    rev, _ = _readable_revision(session, user, revision_id, request)
    return Response(_html_bytes(rev), media_type="text/html; charset=utf-8", headers=_VIEW_HEADERS)


@router.get("/revisions/{revision_id}/download")
def download_revision(revision_id: str, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    rev, chat = _readable_revision(session, user, revision_id, request)
    name = f"{_slug(chat.title)}-{rev.label}.html"
    return Response(
        _html_bytes(rev),
        media_type="text/html; charset=utf-8",
        headers={
            "Content-Disposition": f'attachment; filename="{name}"',
            "X-Content-Type-Options": "nosniff",
            "Cache-Control": "private, no-store",
        },
    )


@router.get("/chats/{chat_id}/download")
def download_chat(chat_id: str, request: Request, user: User = Depends(current_user), session: Session = Depends(get_session)):
    """Every revision of a chat as one .zip: <chat>-A.html, <chat>-B.html, ..."""
    try:
        chat = _chat_for_reader(session, user, chat_id, request)
    except HTTPException:
        raise HTTPException(404, "That chat wasn't found.") from None
    revs = session.scalars(select(Revision).where(Revision.chat_id == chat.id).order_by(Revision.created_at, Revision.id)).all()
    if not revs:
        raise HTTPException(404, "This chat has no screens yet.")
    slug = _slug(chat.title)
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        for r in revs:
            try:
                z.writestr(f"{slug}-{r.label}.html", _html_bytes(r))
            except HTTPException:
                continue  # a file that has gone is left out, not a failed download
    return Response(
        buf.getvalue(),
        media_type="application/zip",
        headers={"Content-Disposition": f'attachment; filename="{slug}.zip"', "Cache-Control": "private, no-store"},
    )
