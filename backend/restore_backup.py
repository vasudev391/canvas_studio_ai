"""Puts an older copy of the database back. Stop the app first.

    python3 backend/restore_backup.py                       shows the copies
    python3 backend/restore_backup.py daily-2026-12-30.db   puts that one back

What was there is kept in backups/ too, so this can be undone the same way.
Uploaded files are not part of a copy."""

import shutil
import sqlite3
import sys
from contextlib import closing
from datetime import datetime
from pathlib import Path

import local


def copies() -> list[str]:
    return sorted((p.name for p in (local.DATA / "backups").glob("*.db")), reverse=True)


def restore(name: str) -> Path:
    if name not in copies():
        sys.exit(f"There is no copy called {name}. These are there:\n  " + ("\n  ".join(copies()) or "none yet"))
    db, copy = local.DATA / "studio.db", local.DATA / "backups" / name
    kept = copy.with_name(f"before-restore-{datetime.now():%Y%m%d-%H%M%S}.db")
    if db.exists():
        with closing(sqlite3.connect(db, timeout=2)) as c:
            try:
                c.execute("PRAGMA journal_mode = DELETE").close()  # refused while somebody has it open
            except sqlite3.OperationalError:
                sys.exit("The app is using the database. Stop the app and try again. Nothing was changed.")
        shutil.copyfile(db, kept)
        kept.chmod(0o600)
    new = db.with_name("studio.db.restored")
    shutil.copyfile(copy, new)
    new.chmod(0o600)
    new.replace(db)
    return kept


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("Copies of the database, the newest first:\n  " + ("\n  ".join(copies()) or "none yet"))
        print("To put one back, stop the app and run: python3 backend/restore_backup.py NAME")
    else:
        old = restore(sys.argv[1])
        print(f"Done. Start the app again. What was there before is kept in {old}")
