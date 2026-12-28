"""The 10 accounts for trying the app, made by hand with make_test_accounts.py."""

from sqlalchemy import select

from app.models import User
from make_test_accounts import create_accounts

from .conftest import login


def test_makes_ten_accounts_once(client, session, tmp_path):
    out = tmp_path / "test_accounts.txt"
    assert create_accounts(session, out) == 10
    made = session.scalars(select(User).where(User.email.like("test.%"))).all()
    assert sorted(u.role for u in made) == ["admin"] * 2 + ["user"] * 8
    assert all(u.status == "active" and u.email.endswith("@example.com") and not u.must_change_password for u in made)
    assert out.stat().st_mode & 0o777 == 0o600

    rows = [line.split() for line in out.read_text().splitlines() if "@example.com" in line]
    assert len(rows) == 10
    for role, email, password in rows:
        assert login(client, email, password, as_admin=role == "admin").status_code == 200

    before = out.read_text()
    assert create_accounts(session, out) == 0
    assert out.read_text() == before
