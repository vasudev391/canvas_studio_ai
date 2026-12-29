"""Problems found in the review of the whole server, each with its test."""

import json
import sqlite3
import subprocess
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta

import pytest
from sqlalchemy import select

import local
from app.db import make_engine, make_sessionmaker, utcnow
from app.models import EmailOutbox, LlmProviderRow, Message, Revision, UsageEvent, User
from app.schemas.studio import FileIn, ReadPartIn
from app.services import auth, git_source, llm_client
from app.services.llm_client import clean_plan, extract_html

from .conftest import USER_EMAIL, USER_PW, bearer, login
from .test_git_source import _git, clone, server  # noqa: F401  (fixtures)
from .test_plan import PLAN, SeqLlm, _plan
from .test_safe_updates import _alembic, _backups, data  # noqa: F401  (fixture)
from .test_studio import HTML_ANSWER, MINE, FakeLlm, _chat, _provider, dns  # noqa: F401  (fixture)

PNG = "data:image/png;base64,iVBORw0KGgo="


@pytest.fixture
def engine(tmp_path):
    """A real file, as in use: the shared in-memory one can't serve requests side by side."""
    from app.db import Base

    eng = make_engine(f"sqlite:///{tmp_path / 'test.db'}")
    Base.metadata.create_all(eng)
    yield eng
    eng.dispose()


class SlowLlm(FakeLlm):
    """Doesn't answer before `go` is set. `started` counts the calls that came in."""

    def __init__(self, **k):
        super().__init__(**k)
        self.go, self.started = threading.Event(), threading.Semaphore(0)

    def __call__(self, *a):
        self.started.release()
        assert self.go.wait(20)
        return super().__call__(*a)


def _generate(client, token, chat_id, **more):
    return client.post("/api/generate-ui", json={"chat_id": chat_id, "prompt": "A login screen", **more}, headers=bearer(token))


# ------------------------------------------------- where a model may live


@pytest.mark.parametrize("change", [
    {"base_url": "https://njgroup.openai.azure.com/v1"}, {"base_url": "https://njgroup-evil.com/v1"}, {"base_url": "http://sneaky.internal/v1"},
    {"base_url": "http://link.local/v1"}, {"base_url": "http://10.0.0.9", "chat_path": "@njgroup-evil.com/v1"}, {"base_url": "http://10.0.0.9", "models_path": ".njgroup-evil.com/v1"},
])
def test_a_users_model_cant_lead_outside_the_network(client, user_token, dns, change):  # noqa: F811
    client.app.state.llm_probe = lambda *a, **k: {"ok": True}
    for path in ("providers", "test"):
        assert client.post(f"/api/llm/{path}", json={**MINE, **change}, headers=bearer(user_token)).status_code == 422, path


def test_a_company_name_with_a_private_address_is_fine(client, user_token, dns):  # noqa: F811
    assert client.post("/api/llm/providers", json={**MINE, "base_url": "https://qwen.njgroup.in/v1"}, headers=bearer(user_token)).status_code == 200


def test_the_address_is_checked_again_before_every_call(dns, monkeypatch):  # noqa: F811
    sent = []
    monkeypatch.setattr(llm_client.httpx, "post", lambda url, **k: sent.append(url))
    monkeypatch.setattr(llm_client.httpx, "get", lambda url, **k: sent.append(url))
    mine = LlmProviderRow(name="Mine", kind="vllm", base_url="http://qwen.njgroup.in/v1", model="m", owner_id="someone", settings_json={})
    dns["qwen.njgroup.in"] = "20.1.1.1"  # it moved after it was saved
    with pytest.raises(RuntimeError, match="company network"):
        llm_client.complete(mine, [{"role": "user", "content": "x"}], 0)
    assert llm_client.probe(mine)["ok"] is False
    assert sent == []


# ---------------------------------------------------------------- pictures


@pytest.mark.parametrize("url", ["http://10.0.0.1/a.png", "file:///etc/passwd", "data:image/png,plain"])
def test_a_picture_is_never_an_address_the_model_opens(client, admin_token, user_token, url):
    fake = client.app.state.llm = FakeLlm()
    _provider(client, admin_token)
    chat = _chat(client, user_token)["id"]
    assert _generate(client, user_token, chat, files=[{"name": "a.png", "mime": "image/png", "data_url": url}]).status_code == 422
    assert client.post("/api/read-part", json={"chat_id": chat, "title": "x", "images": [url]}, headers=bearer(user_token)).status_code == 422
    assert fake.calls == []


def test_a_damaged_upload_is_said_plainly(client, admin_token, user_token):
    client.app.state.llm = FakeLlm()
    _provider(client, admin_token)
    r = _generate(client, user_token, _chat(client, user_token)["id"], files=[{"name": "a.png", "mime": "image/png", "data_url": "data:image/png;base64,abcde"}])
    assert r.status_code == 422 and "a.png" in r.json()["detail"]


# ------------------------------------------------------- several at a time


def test_requests_side_by_side_dont_pass_the_daily_limit(client, session, admin_token, user_token):
    slow = client.app.state.llm = SlowLlm()
    _provider(client, admin_token)
    chats = [_chat(client, user_token)["id"] for _ in range(2)]
    uid = session.scalar(select(User.id).where(User.email == USER_EMAIL))
    session.add_all(UsageEvent(user_id=uid, kind="generate", success=True, created_at=utcnow()) for _ in range(19))
    session.commit()
    with ThreadPoolExecutor(2) as pool:
        first = pool.submit(_generate, client, user_token, chats[0])
        assert slow.started.acquire(timeout=10)
        second = pool.submit(_generate, client, user_token, chats[1])
        time.sleep(0.5)
        slow.go.set()
        assert first.result().status_code == 200
        assert second.result().status_code == 429
    assert client.get("/api/me/usage", headers=bearer(user_token)).json()["day_used"] == 20


def test_a_plan_approved_twice_is_built_once(client, session, admin_token, user_token):
    client.app.state.llm = SeqLlm([json.dumps(PLAN)])
    _provider(client, admin_token)
    chat = _chat(client, user_token)["id"]
    plan_id = _plan(client, user_token, chat).json()["message_id"]
    slow = client.app.state.llm = SlowLlm()
    with ThreadPoolExecutor(2) as pool:
        first = pool.submit(_generate, client, user_token, chat, prompt="", plan_message_id=plan_id)
        assert slow.started.acquire(timeout=10)
        second = pool.submit(_generate, client, user_token, chat, prompt="", plan_message_id=plan_id)
        time.sleep(0.5)
        slow.go.set()
        assert (first.result().status_code, second.result().status_code) == (200, 409)
    assert len(session.scalars(select(Revision)).all()) == 1


def test_one_chat_builds_one_screen_at_a_time(client, session, admin_token, user_token):
    slow = client.app.state.llm = SlowLlm()
    _provider(client, admin_token)
    chat = _chat(client, user_token)["id"]
    with ThreadPoolExecutor(2) as pool:
        first = pool.submit(_generate, client, user_token, chat)
        assert slow.started.acquire(timeout=10)
        second = pool.submit(_generate, client, user_token, chat)
        time.sleep(0.5)
        slow.go.set()
        assert first.result().status_code == 200
        assert second.result().status_code == 409 and "still working" in second.result().json()["detail"]
    slow.answer = slow.answer.replace("Login", "Sign in")
    assert _generate(client, user_token, chat).json()["revision"]["id"] == "B"  # free again


def test_one_person_cant_fill_the_server_with_waiting_requests(client, admin_token, user_token):
    slow = client.app.state.llm = SlowLlm()
    _provider(client, admin_token)
    chats = [_chat(client, user_token)["id"] for _ in range(4)]
    with ThreadPoolExecutor(4) as pool:
        running = [pool.submit(_generate, client, user_token, c) for c in chats[:3]]
        assert all(slow.started.acquire(timeout=10) for _ in running)
        extra = pool.submit(_generate, client, user_token, chats[3])
        time.sleep(0.5)
        slow.go.set()
        assert extra.result().status_code == 429 and "at once" in extra.result().json()["detail"]
        assert [r.result().status_code for r in running] == [200] * 3


def test_everyone_together_cant_either(client, admin_token, user_token, monkeypatch):
    from app.services import running

    monkeypatch.setattr(running, "TOTAL", 1)
    slow = client.app.state.llm = SlowLlm()
    _provider(client, admin_token)
    mine, theirs = _chat(client, user_token)["id"], _chat(client, admin_token)["id"]
    with ThreadPoolExecutor(2) as pool:
        first = pool.submit(_generate, client, user_token, mine)
        assert slow.started.acquire(timeout=10)
        second = pool.submit(_generate, client, admin_token, theirs)
        time.sleep(0.5)
        slow.go.set()
        assert first.result().status_code == 200
        assert second.result().status_code == 429 and "busy" in second.result().json()["detail"]


def test_a_model_test_and_a_git_import_dont_hold_the_database(client, engine, user_token, monkeypatch):
    held = []
    client.app.state.llm_probe = lambda *a, **k: (held.append(engine.pool.checkedout()), {"ok": True})[1]
    monkeypatch.setattr(git_source, "read", lambda *a: (held.append(engine.pool.checkedout()), ("x", []))[1])
    assert client.post("/api/llm/test", json=MINE, headers=bearer(user_token)).status_code == 200
    assert client.post("/api/projects/clone", json={"url": "https://example.com/x.git"}, headers=bearer(user_token)).status_code == 200
    assert held == [0, 0]


# ------------------------------------------------- what the model answers


def test_a_plan_without_a_screen_can_be_approved_again(client, session, admin_token, user_token):
    client.app.state.llm = SeqLlm([json.dumps(PLAN), "Which bank is this for?", HTML_ANSWER])
    _provider(client, admin_token)
    chat = _chat(client, user_token)["id"]
    plan_id = _plan(client, user_token, chat).json()["message_id"]
    r = _generate(client, user_token, chat, prompt="", plan_message_id=plan_id)
    assert r.status_code == 200 and r.json()["revision"] is None
    session.expire_all()
    assert session.get(Message, plan_id).plan_json["status"] == "waiting"
    assert _generate(client, user_token, chat, prompt="", plan_message_id=plan_id).json()["revision"]["id"] == "A"


@pytest.mark.parametrize("bad", [{"a": 1}, 7, "one thing", True, [None, 3, ["x"]]])
def test_a_plan_of_any_shape_is_read(bad):
    plan = clean_plan({"summary": "x", "screens": bad, "questions": bad, "assumptions": bad})
    assert all(isinstance(q["question"], str) and isinstance(q["options"], list) for q in plan["questions"])


def test_one_option_isnt_cut_into_letters():
    assert clean_plan({"summary": "x", "questions": {"question": "Dark mode?", "options": "Yes"}})["questions"] == [{"question": "Dark mode?", "options": ["Yes"]}]
    assert clean_plan({"summary": "x", "screens": ["Login"]})["screens"] == [{"name": "Login", "purpose": ""}]


def test_an_odd_document_answer_and_empty_token_counts_dont_crash(client, admin_token, user_token):
    client.app.state.llm = lambda *a: ('{"summary": null, "screens": "Login", "questions": {"q": 1}}', {"prompt_tokens": None, "completion_tokens": "x"})
    _provider(client, admin_token)
    r = client.post("/api/analyze-brd", json={"file": {"name": "a.txt", "text": "x"}}, headers=bearer(user_token))
    assert r.status_code == 200, r.text
    assert r.json()["summary"] == "" and r.json()["screens"][0]["name"] == "Login" and isinstance(r.json()["questions"], list)


def test_code_that_isnt_a_page_isnt_a_screen():
    assert extract_html('Here:\n```json\n{"a": "<b>"}\n```')[0] is None
    assert extract_html("```dart\nList<int> x;\n```")[0] is None
    assert "<h1>" in extract_html("```\n<h1>Hi</h1>\n```")[0]


def test_sending_again_after_a_failure_doesnt_repeat_the_files(client, admin_token, user_token):
    client.app.state.llm = FakeLlm(fail=True)
    _provider(client, admin_token)
    chat = _chat(client, user_token)["id"]
    for _ in range(2):
        assert _plan(client, user_token, chat).status_code == 502
    fake = client.app.state.llm = SeqLlm([json.dumps(PLAN), HTML_ANSWER])
    plan_id = _plan(client, user_token, chat).json()["message_id"]
    _generate(client, user_token, chat, prompt="", plan_message_id=plan_id)
    assert [str(c).count("S1 Loan form: amount") for c in fake.calls] == [1, 1]


# ----------------------------------------------------------- personal data


def test_personal_data_in_files_is_hidden_on_the_server_too():
    text = "Aadhaar 234567890123 or 2345 6789 0123, PAN ABCDE1234F, 9876543210, +91 98765 43210, a.b@example.com. Amount 125000, id 1234567."
    for got in (FileIn(name="a", text=text).text, ReadPartIn(chat_id="c", title="t", text=text).text):
        assert got == "Aadhaar [Aadhaar] or [Aadhaar], PAN [PAN], [mobile], [mobile], [e-mail]. Amount 125000, id 1234567."


def test_hiding_stays_fast_on_long_words():
    start = time.perf_counter()
    FileIn(name="a", text="a" * 300_000)
    assert time.perf_counter() - start < 1


# ---------------------------------------------------------------- sign-in


def test_guessing_side_by_side_gets_no_more_tries(client, monkeypatch):
    checked = []
    monkeypatch.setattr(auth, "verify_password", lambda p, h: (checked.append(p), time.sleep(0.1), p == USER_PW)[2])
    with ThreadPoolExecutor(15) as pool:
        codes = [r.status_code for r in pool.map(lambda i: login(client, USER_EMAIL, f"wrong {i}"), range(15))]
    assert len(checked) <= 5 and set(codes) <= {401, 403}
    assert login(client, USER_EMAIL, USER_PW).status_code == 403


def test_an_unknown_email_takes_as_long_as_a_wrong_password(client, monkeypatch):
    checked, real = [], auth.verify_password
    monkeypatch.setattr(auth, "verify_password", lambda p, h: (checked.append(h), real(p, h))[1])
    assert login(client, "nobody@example.com", "x").status_code == 401
    assert len(checked) == 1 and checked[0].startswith("$argon2")


# ---------------------------------------------------------------- updates


def _tables(path):
    with sqlite3.connect(path) as db:
        return {r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}


def test_an_update_that_fails_changes_nothing(data, monkeypatch):  # noqa: F811
    env, db = _alembic(data, "upgrade", "22689a02e79e"), data / "studio.db"
    before = _tables(db)

    def half_way(*a, env, **k):
        with sqlite3.connect(env["DATABASE_URL"].removeprefix("sqlite:///")) as c:
            c.execute("CREATE TABLE half (x)")
        return subprocess.CompletedProcess(a, 1, "", "stopped")

    with monkeypatch.context() as m:
        m.setattr(local.subprocess, "run", half_way)
        for _ in range(6):
            with pytest.raises(SystemExit, match="Nothing was changed"):
                local.migrate(env)
    assert _tables(db) == before and _backups(data) == []
    assert [p.name for p in data.iterdir() if p.is_file()] == ["studio.db"]
    local.migrate(env)
    assert "shares" in " ".join(_tables(db)) and len(_backups(data)) == 1


def test_a_database_without_a_version_is_left_alone(data):  # noqa: F811
    with sqlite3.connect(data / "studio.db") as db:
        db.execute("CREATE TABLE users (id)")
    with pytest.raises(SystemExit, match="Nothing was changed"):
        local.migrate({"DATABASE_URL": f"sqlite:///{data / 'studio.db'}", "JWT_SECRET": "x" * 40, "PATH": ""})
    assert _tables(data / "studio.db") == {"users"}


def test_a_database_in_use_is_not_swapped(data):  # noqa: F811
    env = _alembic(data, "upgrade", "22689a02e79e")
    engine = make_engine(env["DATABASE_URL"])
    with engine.connect() as c:  # the app, still running
        c.exec_driver_sql("SELECT 1 FROM users")
        with pytest.raises(SystemExit, match="using it"):
            local.migrate(env)
    engine.dispose()
    local.migrate(env)


# ----------------------------------------------------------- housekeeping


def test_the_server_itself_deletes_old_data_and_sends_mail(engine, session, settings, monkeypatch):
    from app import jobs

    sent = []
    monkeypatch.setattr(jobs.email, "smtp_sender", lambda s: lambda *a: sent.append(a))
    settings.smtp_host = "smtp.example.com"
    session.add(EmailOutbox(to_email="a@example.com", template="approved", payload_json={}))
    uid = session.scalar(select(User.id))
    from app.models import Chat

    chat = Chat(user_id=uid, title="x")
    session.add(chat)
    session.flush()
    session.add(Message(chat_id=chat.id, sender="user", text="old", created_at=utcnow() - timedelta(days=400)))
    session.add(Message(chat_id=chat.id, sender="user", text="new"))
    session.commit()
    stop = jobs.start(make_sessionmaker(engine), settings)
    for _ in range(50):
        if sent and session.scalars(select(Message.text)).all() == ["new"]:
            break
        time.sleep(0.1)
    stop.set()
    assert len(sent) == 1 and session.scalars(select(Message.text)).all() == ["new"]


def test_housekeeping_starts_with_the_server(settings, tmp_path, monkeypatch):
    from app import jobs, main

    started = []
    settings.database_url = f"sqlite:///{tmp_path / 'boot.db'}"
    monkeypatch.setattr(main, "get_settings", lambda: settings)
    monkeypatch.setattr(jobs, "start", lambda *a: started.append(a))
    main._bootstrap()
    assert len(started) == 1


# ------------------------------------------------------------ Git imports


@pytest.fixture
def heavy(tmp_path, server):  # noqa: F811
    """A small repository to download whose one Dart file is 8 MB."""
    work = tmp_path / "work"
    (work / "lib" / "big.dart").write_bytes(b"0" * 8_000_000)
    _git("add", "-A", cwd=work)
    _git("commit", "-qm", "big", cwd=work)
    _git("clone", "-q", "--bare", str(work), str(tmp_path / "srv" / "heavy.git"))
    return f"{server}/heavy.git"


def test_a_big_file_is_never_read_into_memory(heavy, clone, monkeypatch):  # noqa: F811
    read, real = [], subprocess.Popen.communicate

    def communicate(self, *a, **k):
        out = real(self, *a, **k)
        read.append(len(out[0] or b"") if "http-backend" not in self.args else 0)
        return out

    monkeypatch.setattr(subprocess.Popen, "communicate", communicate)
    files = clone(heavy).json()["files"]
    assert [f["path"] for f in files] == ["lib/a.dart", "pubspec.yaml"]
    assert max(read) < 100_000


def test_a_copy_that_fills_the_disk_is_stopped(server, clone, monkeypatch):  # noqa: F811
    monkeypatch.setattr(git_source, "MAX_DISK", 10)
    r = clone(f"{server}/demo_app.git")
    assert r.status_code == 422 and "too big" in r.json()["detail"]
