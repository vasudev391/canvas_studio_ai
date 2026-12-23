"""One data folder, the served web build, and the PostgreSQL export."""

import os
import subprocess
import sys
from datetime import UTC, datetime

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, func, select, text
from sqlalchemy.orm import Session

import app.models as m
import local
import to_postgres
from app.config import Settings
from app.db import Base
from app.main import create_app

PG = os.environ.get("TEST_POSTGRES_URL")
TRICKY = "O'Brien \\ 100% :name\n\"ગુજરાતી\" 🎨 {x}"


@pytest.fixture
def data(tmp_path, monkeypatch):
    monkeypatch.setattr(local, "DATA", tmp_path / "my data")
    monkeypatch.setattr(local, "SERVER_ENV", tmp_path / "my data" / "server.env")
    monkeypatch.setattr(local, "ACCOUNTS_ENV", tmp_path / "dev_accounts.env")
    for k in ("DATABASE_URL", "JWT_SECRET", "STORAGE_DIR", "POSTGRES_URL"):
        monkeypatch.delenv(k, raising=False)
    local.ACCOUNTS_ENV.write_text("ADMIN_PASSWORD=admin&$1\t\nLLM_MODEL=qwen3-vl:4b\n")
    return tmp_path / "my data"


def test_settings_point_at_one_folder_and_keep_their_keys(data):
    first, second = local.settings_env(), local.settings_env()
    assert first["DATABASE_URL"] == f"sqlite:///{data}/studio.db"
    assert first["STORAGE_DIR"] == f"{data}/files"
    assert first["DEFAULT_ADMIN_PASSWORD"] == "admin&$1"
    assert first["LLM_MODEL"] == "qwen3-vl:4b"
    assert len(first["JWT_SECRET"]) > 40 and first["JWT_SECRET"] == second["JWT_SECRET"]
    assert local.SERVER_ENV.stat().st_mode & 0o777 == 0o600


def test_postgres_url_uses_the_installed_driver():
    s = Settings(_env_file=None, database_url="postgresql://u:p@h/db")
    assert s.database_url == "postgresql+psycopg://u:p@h/db"


def test_web_build_is_served_next_to_the_api(engine, session, settings, tmp_path):
    web = tmp_path / "web"
    settings.web_dir = str(web)
    with TestClient(create_app(settings, engine)) as c:
        assert c.get("/").status_code == 404  # not built yet, but the API works
        web.mkdir()
        (web / "index.html").write_text("<title>app</title>")
        r = c.get("/")
        assert "<title>app" in r.text and r.headers["cache-control"] == "no-cache"
        assert c.get("/api/health").json() == {"ok": True, "app": "nj-canvas-ai"}
        assert c.get("/api/chats").status_code == 401


def fill(url):
    engine = create_engine(url)
    with Session(engine) as s:
        s.add(m.User(id="u1", email="a@nj.in", name=TRICKY, password_hash="h", role="user", status="active", approved_by="u2"))
        s.add(m.User(id="u2", email="b@nj.in", name="B", password_hash="h", role="admin", status="active"))
        s.add(m.Chat(id="c1", user_id="u1", title="Home", created_at=datetime(2026, 12, 23, 9, 30, tzinfo=UTC), project_id="gone"))
        s.add(m.Message(id="m1", chat_id="c1", sender="user", text=TRICKY + "\x00", plan_json={"q": TRICKY}))
        s.add(m.Message(id="m2", chat_id="missing", sender="user", text="orphan"))
        s.add(m.Comment(id="k1", chat_id="c1", author_id="u1", body="reply", parent_id="k2", x=0.25))
        s.add(m.Comment(id="k2", chat_id="c1", author_id="u2", body="first"))
        s.commit()
    return engine


def test_export_orders_rows_and_reports_broken_links(data):
    local.migrate(local.settings_env())
    with fill(f"sqlite:///{data}/studio.db").connect() as c:
        statements, counts, notes = to_postgres.data_sql(c)
    joined = "\n".join(statements)
    assert joined.index('INSERT INTO "users"') < joined.index('INSERT INTO "chats"') < joined.index('INSERT INTO "messages"')
    assert """UPDATE "comments" SET "parent_id" = 'k2' WHERE "id" = 'k1';""" in joined
    assert counts["messages"] == 1 and "orphan" not in joined
    assert notes == [
        "chats: cleared 1 link(s) to records that no longer exist",
        "messages: left out 1 row(s) whose parent record no longer exists",
    ]


def test_export_stops_on_text_postgres_would_refuse():
    with pytest.raises(ValueError, match="users.name has a value of 121"):
        to_postgres.literal("x" * 121, m.User.__table__.c.name)


@pytest.fixture
def pg():
    if not PG:
        pytest.skip("set TEST_POSTGRES_URL to an empty throwaway database")
    engine = create_engine(Settings(_env_file=None, database_url=PG).database_url)
    reset = "DROP SCHEMA public CASCADE; CREATE SCHEMA public"
    with engine.begin() as c:
        c.execute(text(reset))
    yield engine
    engine.dispose()


def run(*args, **env):
    full = os.environ | {"NJ_NO_VENV": "1", "NJ_DATA_DIR": str(local.DATA)} | env
    return subprocess.run([sys.executable, str(local.BACKEND / "to_postgres.py"), *args], env=full, capture_output=True, text=True)


def check(pg):
    with Session(pg) as s:
        assert s.get(m.User, "u1").name == TRICKY and s.get(m.User, "u1").approved_by == "u2"
        assert s.get(m.Message, "m1").text == TRICKY and s.get(m.Message, "m1").plan_json == {"q": TRICKY}
        assert s.get(m.Chat, "c1").created_at == datetime(2026, 12, 23, 9, 30, tzinfo=UTC)
        assert (s.get(m.Comment, "k1").parent_id, s.get(m.Comment, "k1").x) == ("k2", 0.25)
        assert s.scalar(select(func.count()).select_from(m.User)) == 2
        assert set(Base.metadata.tables) <= set(s.scalars(text("select tablename from pg_tables where schemaname='public'")))


def test_sql_file_imports_with_psql(data, pg):
    local.migrate(local.settings_env())
    fill(f"sqlite:///{data}/studio.db")
    r = run()
    assert r.returncode == 0, r.stderr
    (file,) = (data / "postgres").glob("*.sql")
    assert file.stat().st_mode & 0o777 == 0o600
    subprocess.run(["psql", PG, "-q", "-v", "ON_ERROR_STOP=1", "-f", str(file)], check=True, capture_output=True)
    check(pg)


def test_copy_refuses_to_overwrite_without_replace(data, pg):
    local.migrate(local.settings_env())
    fill(f"sqlite:///{data}/studio.db")
    assert (r := run("--copy", POSTGRES_URL=PG)).returncode == 0, r.stderr
    check(pg)
    r = run("--copy", POSTGRES_URL=PG)
    assert r.returncode != 0 and "already holds data" in r.stderr
    assert (r := run("--copy", "--replace", POSTGRES_URL=PG)).returncode == 0, r.stderr
    check(pg)
