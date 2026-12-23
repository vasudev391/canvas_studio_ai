import os

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import close_all_sessions, sessionmaker
from sqlalchemy.pool import StaticPool

from app.config import Settings

ADMIN_EMAIL = "johndeo@gmail.com"
USER_EMAIL = "catdeo@gmail.com"
ADMIN_PW = "Test-Admin-Pass1!"
USER_PW = "Test-User-Pass1!"


@pytest.fixture
def settings(tmp_path):
    return Settings(
        storage_dir=str(tmp_path / "files"),
        database_url="sqlite://",
        jwt_secret="test-secret-test-secret-test-secret-123",
        key_encryption_key="",
        default_admin_email=ADMIN_EMAIL,
        default_admin_password=ADMIN_PW,
        default_user_email=USER_EMAIL,
        default_user_password=USER_PW,
        _env_file=None,
    )


@pytest.fixture
def engine():
    from app.db import Base
    import app.models  # noqa: F401  (registers tables)

    if url := os.environ.get("TEST_POSTGRES_URL"):  # an empty throwaway database: every table is dropped
        eng = create_engine(Settings(database_url=url, _env_file=None).database_url)
        Base.metadata.drop_all(eng)
    else:
        eng = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(eng)
    yield eng
    close_all_sessions()  # one left open would block the next test's DROP TABLE on PostgreSQL
    eng.dispose()


@pytest.fixture
def session(engine, settings):
    from app.seed import run

    s = sessionmaker(bind=engine, expire_on_commit=False)()
    run(s, settings)
    yield s
    s.close()


@pytest.fixture
def client(engine, session, settings):
    from app.main import create_app

    app = create_app(settings=settings, engine=engine)
    with TestClient(app) as c:
        yield c


def login(client, email, password, as_admin=False):
    return client.post("/api/auth/login", json={"email": email, "password": password, "as_admin": as_admin})


def bearer(token):
    return {"Authorization": f"Bearer {token}"}


@pytest.fixture
def admin_token(client):
    return login(client, ADMIN_EMAIL, ADMIN_PW, as_admin=True).json()["access"]


@pytest.fixture
def user_token(client):
    return login(client, USER_EMAIL, USER_PW).json()["access"]
