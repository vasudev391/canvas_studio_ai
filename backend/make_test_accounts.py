"""Makes 10 accounts for testing the app: 8 users and 2 admins.

    python3 backend/make_test_accounts.py

The passwords are written to studio-data/test_accounts.txt, outside the code,
readable only by you. Running it again changes nothing.
"""

import os
import sys
from pathlib import Path

import local

NAMES = ["Asha Test", "Bina Test", "Chirag Test", "Deepa Test", "Esha Test", "Farhan Test", "Gauri Test", "Hiren Test"]
ACCOUNTS = [("user", f"test.user{i:02}@example.com", name) for i, name in enumerate(NAMES, 1)]
ACCOUNTS += [("admin", f"test.admin{i:02}@example.com", f"Admin {i} Test") for i in (1, 2)]


def create_accounts(session, out: Path) -> int:
    """Adds the accounts that don't exist yet; returns how many."""
    from sqlalchemy import select

    from app.db import utcnow
    from app.models import User
    from app.services.security import hash_password, temp_password

    have = set(session.scalars(select(User.email).where(User.email.in_([email for _, email, _ in ACCOUNTS]))))
    new = [(role, email, name, temp_password()) for role, email, name in ACCOUNTS if email not in have]
    if not new:
        return 0
    # The file first: a password that was never written down is lost.
    with os.fdopen(os.open(out, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600), "a") as f:
        os.fchmod(f.fileno(), 0o600)
        f.writelines(f"{role:<6} {email:<28} {password}\n" for role, email, _, password in new)
    for role, email, name, password in new:
        session.add(User(email=email, name=name, password_hash=hash_password(password), role=role, status="active", must_change_password=False, approved_at=utcnow()))
    session.commit()
    return len(new)


def main() -> None:
    local.use_venv()
    env = local.settings_env()
    local.migrate(env)
    os.environ.update(env)
    from sqlalchemy.orm import Session

    from app.config import Settings
    from app.db import make_engine

    out = local.DATA / "test_accounts.txt"
    with Session(make_engine(Settings(_env_file=None).database_url)) as session:
        made = create_accounts(session, out)
    print(f"Made {made} test accounts. The passwords are in {out}" if made else "The test accounts already exist. Nothing was changed.")


if __name__ == "__main__":
    sys.exit(main())
