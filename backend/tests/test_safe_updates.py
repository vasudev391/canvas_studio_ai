"""What people saved in the app survives a restart and a new version of the code."""

import sqlite3
import subprocess
import sys

import pytest
from sqlalchemy import select

import local
from app.config import Settings
from app.models import LlmProviderRow
from app.seed import run as seed
from app.services.secrets import decrypt, encrypt
from tests.conftest import bearer

SECRET = "x" * 40


def _env(**change):
    base = dict(llm_display_name="Qwen", llm_provider="vllm", llm_api_url="http://10.0.0.5:8000/v1", llm_model="qwen3", llm_api_key="sk-env")
    return Settings(_env_file=None, jwt_secret=SECRET, **{**base, **change})


def _models(session):
    session.expire_all()
    return session.scalars(select(LlmProviderRow)).all()


def _edit(session, **change):
    p = _models(session)[0]
    for k, v in change.items():
        setattr(p, k, v)
    session.commit()


def test_a_model_changed_in_the_app_survives_a_restart(session):
    seed(session, _env())
    _edit(session, name="Office Qwen", base_url="http://10.0.0.9:8000/v1", model="qwen-35b", api_key_encrypted=encrypt("sk-mine", SECRET),
          settings_json={"source": "env", "vision": False, "context_window": 65536})
    seed(session, _env())
    p, = _models(session)
    assert (p.name, p.base_url, p.model) == ("Office Qwen", "http://10.0.0.9:8000/v1", "qwen-35b")
    assert decrypt(p.api_key_encrypted, SECRET) == "sk-mine"
    assert p.settings_json["vision"] is False and p.settings_json["context_window"] == 65536


def test_a_new_env_address_never_replaces_or_mixes_with_the_one_saved_in_the_app(session):
    seed(session, _env())
    _edit(session, base_url="http://10.0.0.9:8000/v1")
    seed(session, _env(llm_api_url="http://10.0.0.7:8000/v1", llm_model="qwen4", llm_api_key="sk-new", llm_display_name="Qwen 4"))
    p, = _models(session)
    assert (p.base_url, p.model, decrypt(p.api_key_encrypted, SECRET)) == ("http://10.0.0.9:8000/v1", "qwen3", "sk-env")
    assert p.name == "Qwen 4"  # not touched in the app, so it follows the file


def test_a_model_deleted_in_the_app_stays_deleted_until_the_env_names_another(session):
    seed(session, _env())
    session.delete(_models(session)[0])
    session.commit()
    seed(session, _env())
    assert _models(session) == []
    seed(session, _env(llm_model="qwen4"))
    assert [p.model for p in _models(session)] == ["qwen4"]


def test_a_model_saved_before_this_version_is_kept(session):
    session.add(LlmProviderRow(name="Mine", kind="ollama", base_url="http://localhost:11434/v1", model="qwen3.5:4b", settings_json={"source": "env"}, is_active=True))
    session.commit()
    seed(session, _env())
    p, = _models(session)
    assert (p.name, p.kind, p.model) == ("Mine", "ollama", "qwen3.5:4b")


def test_the_bookkeeping_is_not_shown_to_admins(client, session, admin_token):
    seed(session, _env())
    assert "env_model" not in client.get("/api/admin/settings", headers=bearer(admin_token)).json()


# ------------------------------------------------------------- the database


@pytest.fixture
def data(tmp_path, monkeypatch):
    monkeypatch.setattr(local, "DATA", tmp_path)
    return tmp_path


def _alembic(data, *args):
    env = {"DATABASE_URL": f"sqlite:///{data / 'studio.db'}", "JWT_SECRET": SECRET, "PATH": ""}
    r = subprocess.run([sys.executable, "-m", "alembic", *args], cwd=local.BACKEND, env=env, capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    return env


def _backups(data):
    return sorted((data / "backups").glob("*.db"))


def test_the_database_is_copied_before_its_tables_change(data):
    env = _alembic(data, "upgrade", "22689a02e79e")
    db = sqlite3.connect(data / "studio.db")
    db.execute("INSERT INTO app_settings (key, value_json, updated_at) VALUES ('mine', '1', '2026-01-01')")
    db.commit()
    db.close()
    local.migrate(env)
    copy, = _backups(data)
    assert copy.stat().st_mode & 0o777 == 0o600
    with sqlite3.connect(copy) as old, sqlite3.connect(data / "studio.db") as new:
        assert old.execute("SELECT version_num FROM alembic_version").fetchone() == ("22689a02e79e",)
        assert old.execute("SELECT key FROM app_settings").fetchall() == new.execute("SELECT key FROM app_settings").fetchall() == [("mine",)]
    local.migrate(env)
    assert len(_backups(data)) == 1  # nothing to change, nothing to copy


def test_a_first_start_makes_no_copy(data):
    local.migrate({"DATABASE_URL": f"sqlite:///{data / 'studio.db'}", "JWT_SECRET": SECRET, "PATH": ""})
    assert (data / "studio.db").exists() and _backups(data) == []


def test_only_the_last_copies_are_kept(data):
    env = _alembic(data, "upgrade", "22689a02e79e")
    (data / "backups").mkdir()
    for i in range(7):
        (data / "backups" / f"studio-2025010{i}-000000.db").write_bytes(b"")
    local.migrate(env)
    names = [p.name for p in _backups(data)]
    assert len(names) == 5 and names[0] == "studio-20250103-000000.db" and names[-1] > "studio-2026"


def test_older_code_says_so_instead_of_touching_a_newer_database(data):
    env = _alembic(data, "upgrade", "head")
    with sqlite3.connect(data / "studio.db") as db:
        db.execute("UPDATE alembic_version SET version_num = 'fromthefuture'")
    with pytest.raises(SystemExit, match="newer version"):
        local.migrate(env)


# --------------------------------------------------------------- the server


def _approved_chat(client, session, admin_token, user_token):
    """A plan was approved and the server stopped before the model answered."""
    import json

    from tests.test_plan import PLAN, SeqLlm, _chat, _plan, _vision

    client.app.state.llm = SeqLlm([json.dumps(PLAN), "```html\n<!DOCTYPE html><html><body>built</body></html>\n```"])
    _vision(client, admin_token)
    chat = _chat(client, user_token)
    plan_id = _plan(client, user_token, chat["id"]).json()["message_id"]
    from app.models import Message

    plan = session.get(Message, plan_id)
    plan.plan_json = {**plan.plan_json, "status": "approved"}
    session.add(Message(chat_id=chat["id"], sender="user", text="Approved the plan. Build it."))
    session.commit()
    return chat["id"], plan_id


def test_a_build_cut_short_by_a_restart_can_be_approved_again(client, session, settings, admin_token, user_token):
    chat, plan_id = _approved_chat(client, session, admin_token, user_token)
    seed(session, settings)
    msgs = client.get(f"/api/chats/{chat}", headers=bearer(user_token)).json()["messages"]
    assert msgs[1]["plan"]["status"] == "waiting"
    assert msgs[-1]["sender"] == "ai" and msgs[-1]["error"] and "stopped" in msgs[-1]["text"]
    seed(session, settings)  # says it once
    assert len(client.get(f"/api/chats/{chat}", headers=bearer(user_token)).json()["messages"]) == len(msgs)
    r = client.post("/api/generate-ui", json={"chat_id": chat, "prompt": "", "plan_message_id": plan_id}, headers=bearer(user_token))
    assert r.status_code == 200 and "built" in r.json()["revision"]["html"]


def test_starting_updated_code_replaces_the_server_that_is_running(tmp_path):
    import json
    import os
    import signal
    import socket
    import time
    import urllib.request

    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    env = {**os.environ, "NJ_DATA_DIR": str(tmp_path), "DATABASE_URL": f"sqlite:///{tmp_path / 'studio.db'}", "NJ_NO_VENV": "1"}
    note = tmp_path / f"server-{port}.json"
    started = []

    def start():
        p = subprocess.Popen([sys.executable, str(local.BACKEND / "start.py"), "--port", str(port)], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        started.append(p)
        return p

    def healthy():
        for _ in range(100):
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{port}/api/health", timeout=1):
                    return True
            except OSError:
                time.sleep(0.2)
        return False

    try:
        first = start()
        assert healthy()
        same = start()
        assert "already running" in same.communicate(timeout=20)[0] and same.returncode == 0 and first.poll() is None

        saved = json.loads(note.read_text())
        note.write_text(json.dumps({**saved, "version": "older"}))
        second = start()
        first.wait(timeout=20)
        assert healthy() and json.loads(note.read_text())["pid"] == second.pid

        note.unlink()  # a server from before this version left no note
        third = start()
        assert "older version" in third.communicate(timeout=20)[0] and third.returncode == 1 and second.poll() is None
    finally:
        for p in started:
            if p.poll() is None:
                p.send_signal(signal.SIGTERM)
                p.wait(timeout=15)


# --------------------------------------------------------- the shared model


def _add(client, token, name):
    return client.post("/api/llm/providers", json={"name": name, "kind": "vllm", "base_url": "http://10.0.0.5:8000/v1", "model": name}, headers=bearer(token)).json()["id"]


def test_there_is_always_a_shared_model_in_use(client, admin_token, user_token):
    def active():
        return client.get("/api/llm/providers", headers=bearer(user_token)).json()["active_id"]

    a = _add(client, admin_token, "a")
    assert active() == a
    b = _add(client, admin_token, "b")
    assert active() == a
    client.delete(f"/api/llm/providers/{a}", headers=bearer(admin_token))
    assert active() == b


def test_a_personal_model_is_never_given_to_everyone(client, session, admin_token, user_token):
    mine = _add(client, user_token, "mine")
    assert session.get(LlmProviderRow, mine).is_active is False
    a = _add(client, admin_token, "a")
    client.delete(f"/api/llm/providers/{a}", headers=bearer(admin_token))
    session.expire_all()
    assert session.get(LlmProviderRow, mine).is_active is False
