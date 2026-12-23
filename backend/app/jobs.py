"""Housekeeping, run every few minutes from cron or a systemd timer:

    cd backend && .venv/bin/python -m app.jobs
"""

from app.config import get_settings
from app.db import make_engine, make_sessionmaker, utcnow
from app.services import app_settings, email, retention


def main() -> None:
    settings = get_settings()
    with make_sessionmaker(make_engine(settings.database_url))() as s:
        sent = email.send_pending(s, settings)
        removed = retention.purge_old(s, int(app_settings.get(s, "retention_days") or 180), utcnow(), settings.storage_dir)
    print(f"emails sent: {sent}, old rows removed: {removed}")


if __name__ == "__main__":
    main()
