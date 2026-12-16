"""Generated screens live as .html files under storage_dir, one per revision.

Layout: <storage_dir>/html/<chat owner id>/<chat id>/<revision id>.html. Nothing under
storage_dir is served as public static files: every read goes through an endpoint that
checks who is asking (see routers/files.py).
"""

import hashlib
import os
from pathlib import Path

from app.config import Settings
from app.db import new_id
from app.models import Chat, Revision


def _folder(settings: Settings, chat: Chat) -> Path:
    return Path(settings.storage_dir) / "html" / chat.user_id / chat.id


def save(settings: Settings, chat: Chat, rev: Revision, html: str) -> None:
    """Writes [html] for [rev] (which belongs to [chat]) and records where it went.
    The write is atomic, so a reader never sees half a file."""
    if not rev.id:
        rev.id = new_id()
    folder = _folder(settings, chat)
    folder.mkdir(parents=True, exist_ok=True)
    data = html.encode("utf-8")
    path = folder / f"{rev.id}.html"
    tmp = path.with_suffix(".tmp")
    tmp.write_bytes(data)
    os.replace(tmp, path)
    rev.file_path = str(path)
    rev.sha256 = hashlib.sha256(data).hexdigest()
    rev.size_bytes = len(data)
    rev.html = ""


def read(rev: Revision) -> str:
    """The revision's HTML: from its file, or from the legacy column for older rows."""
    if rev.file_path:
        p = Path(rev.file_path)
        if p.is_file():
            return p.read_text("utf-8")
        return ""
    return rev.html or ""


def path_for(rev: Revision) -> Path | None:
    """The file on disk, or None for a legacy row (or a file that has gone)."""
    if rev.file_path and Path(rev.file_path).is_file():
        return Path(rev.file_path)
    return None
