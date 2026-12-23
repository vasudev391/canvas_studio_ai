"""Error monitoring: capture, grouping, privacy, the admin list, readable release stacks."""

import json

import pytest
from sqlalchemy import select
from sqlalchemy.orm import sessionmaker

from app.models import ErrorGroup
from app.services import errors, sourcemap
from tests.conftest import bearer


def groups(session):
    session.expire_all()
    return session.scalars(select(ErrorGroup).order_by(ErrorGroup.first_seen)).all()


def send(client, token=None, **body):
    return client.post("/api/errors", json={"kind": "StateError", "message": "Bad state 12", "place": "/chat/1", **body}, headers=bearer(token) if token else {})


def test_same_bug_is_one_row_with_a_count_and_the_people_hit(client, session, user_token, admin_token):
    assert send(client).status_code == 204  # not signed in yet
    send(client, user_token, message="Bad state 99", place="/chat/77")
    send(client, user_token, count=3)
    send(client, admin_token)
    (g,) = groups(session)
    assert (g.count, len(g.user_ids), g.source, g.status) == (6, 2, "app", "open")
    send(client, message="Something else")
    assert len(groups(session)) == 2


def test_a_crash_in_a_route_is_recorded_and_answered_with_cors(client, session, user_token):
    @client.app.get("/api/boom/{x}")
    def boom(x: str):
        raise ValueError("no such thing for vasu@nj.in")

    client.app.router.routes.insert(0, client.app.router.routes.pop())
    r = client.get("/api/boom/7", headers={"Origin": "http://localhost:8080"})
    (g,) = groups(session)
    assert r.status_code == 500 and g.fingerprint[:8] in r.json()["detail"]
    assert r.headers["access-control-allow-origin"] == "http://localhost:8080"
    assert (g.source, g.kind, g.message, g.place) == ("server", "ValueError", "no such thing for <email>", "GET /api/boom/{x}")
    assert "in boom" in g.stack


def test_database_errors_never_store_the_values(session, engine):
    from sqlalchemy.exc import IntegrityError
    from starlette.requests import Request

    e = IntegrityError("INSERT INTO messages", {"text": "my private prompt"}, Exception("NOT NULL constraint failed"))

    class App:
        state = type("S", (), {"sessionmaker": sessionmaker(bind=engine)})

    errors.record_exception(Request({"type": "http", "method": "POST", "path": "/x", "headers": [], "app": App, "query_string": b"", "server": ("h", 1), "scheme": "http"}), e)
    (g,) = groups(session)
    assert g.message == "NOT NULL constraint failed" and "private" not in g.stack


@pytest.mark.parametrize("text, clean", [
    ("mail a.b@nj.in now", "mail <email> now"),
    ("Authorization: Bearer abc.def-1", "Authorization: Bearer <token>"),
    ('{"password": "hunter2"}', '{"password": <hidden>}'),
    ("postgresql://u:pw@host/db", "postgresql://<login>@host/db"),
    ("data:image/png;base64,AAAA== end", "<file> end"),
    ("call 98765 43210", "call <number>"),
    ("line 42 of 100", "line 42 of 100"),
])
def test_scrub(text, clean):
    assert errors.scrub(text, 500) == clean


def test_model_failures_are_recorded_but_ordinary_refusals_are_not(client, session, user_token):
    assert client.get("/api/chats/none", headers=bearer(user_token)).status_code in (404, 405)
    assert client.get("/api/chats").status_code == 401
    assert groups(session) == []
    from fastapi import HTTPException

    @client.app.get("/api/model-down")
    def down():
        raise HTTPException(502, "The model failed: Couldn't reach http://10.0.0.5:8000")

    client.app.router.routes.insert(0, client.app.router.routes.pop())
    assert client.get("/api/model-down").status_code == 502
    (g,) = groups(session)
    assert (g.source, g.kind) == ("model", "HTTP 502")


def test_only_admins_read_the_list_and_a_fixed_error_that_returns_reopens(client, session, user_token, admin_token):
    send(client, user_token, stack="#0 main (lib/x.dart:3)")
    assert client.get("/api/admin/errors", headers=bearer(user_token)).status_code == 403
    (item,) = client.get("/api/admin/errors", headers=bearer(admin_token)).json()["items"]
    assert item["users"] == 1 and "user_ids" not in item
    url = f"/api/admin/errors/{item['id']}"
    assert client.patch(url, json={"status": "fixed"}, headers=bearer(admin_token)).json()["status"] == "fixed"
    assert client.get("/api/admin/errors?status=open", headers=bearer(admin_token)).json()["items"] == []
    send(client, user_token)
    (item,) = client.get("/api/admin/errors?status=open", headers=bearer(admin_token)).json()["items"]
    assert item["came_back"] is True
    text = client.get("/api/admin/errors/report", headers=bearer(admin_token)).json()["text"]
    assert "1 open error\n" in text and "CAME BACK" in text and "lib/x.dart:3" in text


def test_reports_are_limited(client, session, monkeypatch):
    assert [send(client).status_code for _ in range(31)][-2:] == [204, 429]
    monkeypatch.setattr(errors, "MAX_GROUPS", 1)
    assert errors.record(client.app.state.sessionmaker, source="app", kind="New", message="x") is None
    assert len(groups(session)) == 1


def test_saving_a_report_never_raises():
    def broken():
        raise RuntimeError("database is down")

    assert errors.record(broken, source="app", kind="A", message="b") is None


def test_release_stack_becomes_dart_lines_and_the_map_stays_private(client, session, settings, tmp_path):
    # Two generated lines: line 1 col 0 -> chat.dart 10:3 (name send), line 2 col 4 -> app.dart 1:1
    (tmp_path / "main.dart.js.map").write_text(json.dumps({
        "version": 3, "sources": ["../../lib/chat.dart", "org-dartlang-sdk:///app.dart"], "names": ["send"], "mappings": "AASEA;ICTFA",
    }))
    stack = "at a.b (http://localhost:8100/main.dart.js:1:20)\n at http://h/main.dart.js:2:9\n at main.dart.js:99:1"
    out = sourcemap.readable(stack, str(tmp_path))
    assert "lib/chat.dart:10:3 send" in out
    assert "main.dart.js:99:1" in out  # outside the map: left as it was
    settings.web_dir = str(tmp_path)
    from app.main import create_app
    from fastapi.testclient import TestClient

    with TestClient(create_app(settings, session.get_bind())) as c:
        assert c.get("/main.dart.js.map").status_code == 404
