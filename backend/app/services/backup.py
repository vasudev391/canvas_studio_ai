"""One copy of the database a day, next to it in backups/. The last week stays."""

import os
import sqlite3
from contextlib import closing
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

KEEP = 7


def daily(database_url: str, now: datetime, timezone: str) -> Path | None:
    """The new copy, or None when today has one. PostgreSQL has its own tools."""
    path = Path(database_url.removeprefix("sqlite:///"))
    if not database_url.startswith("sqlite:///") or ":memory:" in database_url or not path.is_file():
        return None
    folder = path.parent / "backups"
    copy = folder / f"daily-{now.astimezone(ZoneInfo(timezone)):%Y-%m-%d}.db"
    if copy.exists():
        return None
    folder.mkdir(exist_ok=True, mode=0o700)
    part = copy.with_suffix(".part")
    part.unlink(missing_ok=True)
    os.close(os.open(part, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600))
    try:
        # SQLite's own copy: whole and correct, also while the app is writing.
        with closing(sqlite3.connect(path, timeout=30)) as source, closing(sqlite3.connect(part)) as target:
            source.backup(target)
            target.execute("PRAGMA journal_mode = DELETE").close()
        os.replace(part, copy)
    finally:
        part.unlink(missing_ok=True)
    for old in sorted(folder.glob("daily-*.db"))[:-KEEP]:
        old.unlink()
    return copy
