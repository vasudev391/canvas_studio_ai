from sqlalchemy import select

from app.models import UsagePlan, User
from app.seed import run
from app.services.security import check_password_rule, normalize_email, verify_password

from .conftest import ADMIN_EMAIL, ADMIN_PW, USER_EMAIL


def test_seed_creates_default_accounts_once(session, settings):
    run(session, settings)  # second run (fixture already ran once)
    users = session.scalars(select(User)).all()
    assert len(users) == 2
    admin = session.scalar(select(User).where(User.email == ADMIN_EMAIL))
    assert admin.role == "super_admin"
    assert admin.status == "active"
    assert admin.must_change_password is True
    assert verify_password(ADMIN_PW, admin.password_hash)
    user = session.scalar(select(User).where(User.email == USER_EMAIL))
    assert user.role == "user"
    plans = session.scalars(select(UsagePlan)).all()
    assert len(plans) == 1
    p = plans[0]
    assert (p.monthly_generations, p.daily_generations, p.max_upload_mb, p.is_default) == (100, 20, 25, True)


def test_seed_without_passwords_creates_no_accounts(engine, settings):
    from sqlalchemy.orm import sessionmaker

    settings.default_admin_password = ""
    settings.default_user_password = ""
    with sessionmaker(bind=engine)() as s:
        run(s, settings)
        assert s.scalars(select(User)).all() == []


def test_normalize_email():
    assert normalize_email("  JohnDeo@Gmail.com ") == "johndeo@gmail.com"


def test_password_rule():
    assert check_password_rule("short1!") is not None
    assert check_password_rule("Longpassword1") is not None  # no symbol
    assert check_password_rule("Longpassword!") is not None  # no digit
    assert check_password_rule("Longpass1!x") is None
