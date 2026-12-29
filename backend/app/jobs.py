"""Housekeeping, done by the server itself: sends waiting e-mails every few
minutes, copies the database once a day, and deletes what is older than the retention setting."""

import logging
import threading
import time

from sqlalchemy.orm import sessionmaker

from app.config import Settings
from app.db import utcnow
from app.services import app_settings, backup, email, retention

EVERY = 300  # seconds
CLEAN_EVERY = 24 * 3600

log = logging.getLogger("nj.jobs")


def start(sessions: sessionmaker, settings: Settings) -> threading.Event:
    """Runs in the background until the server stops, or the returned event is set."""
    stop = threading.Event()

    def work() -> None:
        cleaned = None
        while not stop.is_set():
            try:
                backup.daily(settings.database_url, utcnow(), settings.timezone)  # before anything is deleted
            except Exception:  # noqa: BLE001 — tried again next time
                log.exception("The daily copy of the database failed")
            try:
                with sessions() as s:
                    email.send_pending(s, settings)
                    if cleaned is None or time.monotonic() - cleaned > CLEAN_EVERY:
                        retention.purge_old(s, int(app_settings.get(s, "retention_days") or 180), utcnow(), settings.storage_dir)
                        cleaned = time.monotonic()
            except Exception:  # noqa: BLE001 — tried again next time
                log.exception("Housekeeping failed")
            stop.wait(EVERY)

    threading.Thread(target=work, name="housekeeping", daemon=True).start()
    return stop
