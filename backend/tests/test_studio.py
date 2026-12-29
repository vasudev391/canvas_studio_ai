import socket
from datetime import timedelta

import pytest
from sqlalchemy import select

from app.db import utcnow
from app.models import LlmProviderRow, UsageEvent, User

from .conftest import USER_EMAIL, bearer

HTML_ANSWER = "Built a login screen.\n```html\n<!DOCTYPE html><html><body><h1>Login</h1></body></html>\n```"


class FakeLlm:
    def __init__(self, answer=HTML_ANSWER, fail=False):
        self.calls = []
        self.answer = answer
        self.fail = fail

    def __call__(self, provider, messages, temperature):
        self.calls.append(messages)
        if self.fail:
            raise RuntimeError("model server is down")
        return self.answer, {"prompt_tokens": 10, "completion_tokens": 20}


def _provider(client, admin_token):
    r = client.post(
        "/api/llm/providers",
        json={"name": "Qwen", "kind": "vllm", "base_url": "http://qwen:8000/v1", "model": "qwen3", "api_key": "sk-secret"},
        headers=bearer(admin_token),
    )
    assert r.status_code == 200, r.text
    pid = r.json()["id"]
    assert client.post("/api/llm/active", json={"id": pid}, headers=bearer(admin_token)).status_code == 204
    return pid


def _chat(client, token, title="Login"):
    r = client.post("/api/chats", json={"title": title, "project_id": None, "input": "prompt"}, headers=bearer(token))
    assert r.status_code == 200, r.text
    return r.json()


def test_user_sees_only_own_chats(client, admin_token, user_token):
    _chat(client, admin_token, "Admin chat")
    mine = _chat(client, user_token, "My chat")
    chats = client.get("/api/chats", headers=bearer(user_token)).json()["chats"]
    assert [c["title"] for c in chats] == ["My chat"]
    other = client.get("/api/chats", headers=bearer(admin_token)).json()["chats"][0]
    assert client.get(f"/api/chats/{other['id']}", headers=bearer(user_token)).status_code == 404
    assert client.get(f"/api/chats/{mine['id']}", headers=bearer(user_token)).status_code == 200


def test_generate_saves_revision_and_usage_event(client, session, admin_token, user_token):
    fake = FakeLlm()
    client.app.state.llm = fake
    pid = _provider(client, admin_token)
    chat = _chat(client, user_token)
    r = client.post(
        "/api/generate-ui",
        json={"chat_id": chat["id"], "prompt": "A login screen", "provider_id": pid, "files": [{"name": "brd.txt", "mime": "text/plain", "text": "Fields: email"}]},
        headers=bearer(user_token),
    )
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["revision"]["id"] == "A"
    assert "<h1>Login</h1>" in body["revision"]["html"]
    assert body["reply"] == "Built a login screen."
    assert "Fields: email" in str(fake.calls[0])
    full = client.get(f"/api/chats/{chat['id']}", headers=bearer(user_token)).json()
    assert [m["sender"] for m in full["messages"]] == ["user", "ai"]
    assert full["messages"][0]["attachments"][0]["name"] == "brd.txt"
    assert len(full["revisions"]) == 1
    events = session.scalars(select(UsageEvent)).all()
    assert len(events) == 1 and events[0].success and events[0].kind == "generate"


def test_second_generation_is_revision_b_and_sends_previous_html(client, admin_token, user_token):
    fake = FakeLlm()
    client.app.state.llm = fake
    pid = _provider(client, admin_token)
    chat = _chat(client, user_token)
    for title in ("Login", "Sign in"):
        fake.answer = HTML_ANSWER.replace("Login", title)
        r = client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "x", "provider_id": pid, "files": []}, headers=bearer(user_token))
    assert r.json()["revision"]["id"] == "B"
    assert "<h1>Login</h1>" in str(fake.calls[1])


def test_generate_over_limit_no_model_call(client, session, admin_token, user_token):
    fake = FakeLlm()
    client.app.state.llm = fake
    pid = _provider(client, admin_token)
    chat = _chat(client, user_token)
    u = session.scalar(select(User).where(User.email == USER_EMAIL))
    for _ in range(20):
        session.add(UsageEvent(user_id=u.id, kind="generate", success=True, created_at=utcnow() - timedelta(minutes=1)))
    session.commit()
    r = client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "x", "provider_id": pid, "files": []}, headers=bearer(user_token))
    assert r.status_code == 429
    assert "generations today" in r.json()["detail"]
    assert fake.calls == []


def test_model_failure_is_recorded_not_counted(client, session, admin_token, user_token):
    client.app.state.llm = FakeLlm(fail=True)
    pid = _provider(client, admin_token)
    chat = _chat(client, user_token)
    r = client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "x", "provider_id": pid, "files": []}, headers=bearer(user_token))
    assert r.status_code == 502
    assert "model server is down" in r.json()["detail"]
    e = session.scalars(select(UsageEvent)).one()
    assert e.success is False
    assert client.get("/api/me/usage", headers=bearer(user_token)).json()["day_used"] == 0


def test_provider_key_never_returned_and_stored_encrypted(client, session, admin_token, user_token):
    _provider(client, admin_token)
    body = client.get("/api/llm/providers", headers=bearer(user_token)).json()
    p = body["providers"][0]
    assert "api_key" not in p and p["has_api_key"] is True
    assert body["active_id"] == p["id"]
    row = session.scalars(select(LlmProviderRow)).one()
    assert row.api_key_encrypted and "sk-secret" not in row.api_key_encrypted


MINE = {"name": "Mine", "kind": "ollama", "base_url": "http://10.0.0.9:11434/v1", "model": "qwen3.5:4b", "api_key": "sk-mine"}


def test_a_user_sets_up_their_own_model(client, session, admin_token, user_token):
    seen = []
    client.app.state.llm = lambda provider, messages, temperature: (seen.append(provider.name), ("x", {}))[1]
    client.app.state.llm_probe = lambda p, key_secret="": {"ok": True, "message": p.base_url, "models": [], "model_found": True}
    user, admin = bearer(user_token), bearer(admin_token)
    shared = _provider(client, admin_token)
    r = client.post("/api/llm/providers", json=MINE, headers=user)
    assert r.status_code == 200, r.text
    mine = r.json()["id"]
    assert r.json()["personal"] and r.json()["editable"] and "api_key" not in r.json()
    assert client.post("/api/llm/active", json={"id": mine}, headers=user).status_code == 204
    assert client.get("/api/llm/providers", headers=user).json()["active_id"] == mine
    # Nobody else sees it, uses it or gets it as their model.
    others = client.get("/api/llm/providers", headers=admin).json()
    assert others["active_id"] == shared and [p["id"] for p in others["providers"]] == [shared]
    assert client.patch(f"/api/llm/providers/{mine}", json=MINE, headers=admin).status_code == 404
    assert client.post("/api/llm/active", json={"id": mine}, headers=admin).status_code == 404
    chat = _chat(client, user_token)
    client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "A login screen"}, headers=user)
    assert seen == ["Mine"]
    # Back to the shared one, for this person only; then change and remove their own.
    assert client.post("/api/llm/active", json={"id": shared}, headers=user).status_code == 204
    assert client.get("/api/llm/providers", headers=user).json()["active_id"] == shared
    assert client.patch(f"/api/llm/providers/{mine}", json={**MINE, "name": "New name"}, headers=user).json()["name"] == "New name"
    client.post("/api/llm/active", json={"id": mine}, headers=user)
    assert client.delete(f"/api/llm/providers/{mine}", headers=user).status_code == 204
    assert client.get("/api/llm/providers", headers=user).json()["active_id"] == shared


def test_a_user_cannot_touch_the_shared_model(client, admin_token, user_token):
    client.app.state.llm_probe = lambda p, key_secret="": {"ok": True, "message": p.base_url, "models": [], "model_found": True}
    shared, user = _provider(client, admin_token), bearer(user_token)
    listed = client.get("/api/llm/providers", headers=user).json()["providers"][0]
    assert listed["editable"] is False and "extra_headers" not in listed
    assert client.patch(f"/api/llm/providers/{shared}", json=MINE, headers=user).status_code == 403
    assert client.delete(f"/api/llm/providers/{shared}", headers=user).status_code == 403
    # Testing it never sends its key to another address.
    r = client.post("/api/llm/test", json={**MINE, "id": shared, "base_url": "http://10.6.6.6/v1"}, headers=user)
    assert "10.6.6.6" not in r.json()["message"]


@pytest.fixture
def dns(monkeypatch):
    names = {"api.openai.com": "20.1.1.0", "metadata.google.internal": "169.254.169.254", "njgroup.openai.azure.com": "20.1.1.1", "njgroup-evil.com": "20.1.1.2", "sneaky.internal": "20.1.1.3", "qwen.njgroup.in": "10.1.2.3", "link.local": "169.254.169.254"}

    def find(host, port, *a, **k):
        try:
            socket.inet_aton(host)
        except OSError:
            if host not in names:
                raise socket.gaierror("unknown")
            host = names[host]
        return [(socket.AF_INET, socket.SOCK_STREAM, 6, "", (host, port or 80))]

    monkeypatch.setattr(socket, "getaddrinfo", find)
    return names


@pytest.mark.parametrize("url", ["https://api.openai.com/v1", "http://8.8.8.8/v1", "http://169.254.169.254/v1", "http://metadata.google.internal/v1", "ftp://10.0.0.1/v1", ""])
def test_a_users_model_must_be_self_hosted(client, user_token, dns, url):
    assert client.post("/api/llm/providers", json={**MINE, "base_url": url}, headers=bearer(user_token)).status_code == 422


def test_projects_are_per_user_with_profile(client, admin_token, user_token):
    profile = {"colors": [{"name": "primary", "hex": "#FF6B3D"}], "widgets": [{"name": "NjButton", "kind": "button", "uses": 4, "reuse": True}]}
    r = client.post("/api/projects", json={"name": "NJ App", "profile": profile, "state_management": "Riverpod"}, headers=bearer(user_token))
    assert r.status_code == 200, r.text
    pid = r.json()["id"]
    assert r.json()["widget_count"] == 1
    assert client.get("/api/projects", headers=bearer(admin_token)).json()["projects"] == []
    assert client.get(f"/api/projects/{pid}/profile", headers=bearer(user_token)).json()["colors"][0]["hex"] == "#FF6B3D"
    assert client.patch(f"/api/projects/{pid}/widgets/NjButton", json={"reuse": False}, headers=bearer(user_token)).status_code == 204
    assert client.get(f"/api/projects/{pid}/profile", headers=bearer(user_token)).json()["widgets"][0]["reuse"] is False
    assert client.delete(f"/api/projects/{pid}", headers=bearer(user_token)).status_code == 204
    assert client.get("/api/projects", headers=bearer(user_token)).json()["projects"] == []


def test_analyze_brd_counts_as_srs(client, session, admin_token, user_token):
    client.app.state.llm = FakeLlm('{"summary": "Loans app", "screens": [{"code": "S1", "name": "Apply"}], "questions": ["Max amount?"]}')
    pid = _provider(client, admin_token)
    r = client.post("/api/analyze-brd", json={"provider_id": pid, "file": {"name": "brd.txt", "mime": "text/plain", "text": "..."}}, headers=bearer(user_token))
    assert r.status_code == 200, r.text
    assert r.json()["screens"][0]["name"] == "Apply"
    assert session.scalars(select(UsageEvent)).one().kind == "srs"



def test_model_allowlist_is_enforced(client, session, admin_token, user_token):
    client.app.state.llm = FakeLlm()
    allowed = _provider(client, admin_token)
    other = client.post(
        "/api/llm/providers", json={"name": "Other", "kind": "vllm", "base_url": "http://other/v1", "model": "m2"}, headers=bearer(admin_token)
    ).json()["id"]
    uid = session.scalar(select(User).where(User.email == USER_EMAIL)).id
    r = client.put(f"/api/admin/users/{uid}/limits", json={"allowed_provider_ids": [allowed]}, headers=bearer(admin_token))
    assert r.status_code == 200
    assert [p["id"] for p in client.get("/api/llm/providers", headers=bearer(user_token)).json()["providers"]] == [allowed]
    assert client.post("/api/llm/providers", json=MINE, headers=bearer(user_token)).status_code == 403  # the list can't be walked around
    assert client.post("/api/llm/active", json={"id": other}, headers=bearer(user_token)).status_code == 403
    chat = _chat(client, user_token)
    r = client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "x", "provider_id": other, "files": []}, headers=bearer(user_token))
    assert r.status_code == 403
    assert r.json()["detail"] == "Your account can't use this AI model. Ask an admin."
    r = client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "x", "provider_id": allowed, "files": []}, headers=bearer(user_token))
    assert r.status_code == 200


# ------------------------------------------------- a chat's reference project


def _project(client, token, profile, name="Demo App"):
    return client.post("/api/projects", json={"name": name, "profile": profile}, headers=bearer(token)).json()["id"]


def test_an_existing_chat_gets_changes_and_drops_its_project(client, user_token):
    pid, cid = _project(client, user_token, {"colors": []}), _chat(client, user_token)["id"]
    url = f"/api/chats/{cid}/reference"
    assert client.put(url, json={"project_id": pid}, headers=bearer(user_token)).json()["project_id"] == pid
    assert client.get(f"/api/chats/{cid}", headers=bearer(user_token)).json()["project_id"] == pid
    assert client.put(url, json={}, headers=bearer(user_token)).json()["project_id"] is None


def test_reference_must_be_mine_and_only_one(client, admin_token, user_token):
    theirs, cid = _project(client, admin_token, {}), _chat(client, user_token)["id"]
    url = f"/api/chats/{cid}/reference"
    assert client.put(url, json={"project_id": theirs}, headers=bearer(user_token)).status_code == 404
    assert client.put(url, json={"project_id": "a", "style_id": "b"}, headers=bearer(user_token)).status_code == 422
    assert client.put(f"/api/chats/{_chat(client, admin_token)['id']}/reference", json={}, headers=bearer(user_token)).status_code == 404


def test_choosing_a_project_removes_the_style(client, user_token):
    h = bearer(user_token)
    pid, cid = _project(client, user_token, {"colors": [{"name": "p", "hex": "#112233"}]}), _chat(client, user_token)["id"]
    style = client.post("/api/styles", json={"name": "Shared", "source_project_id": pid}, headers=h).json()["id"]
    r = client.put(f"/api/chats/{cid}/reference", json={"style_id": style}, headers=h).json()
    assert (r["style_id"], r["style_name"], r["project_id"]) == (style, "Shared", None)
    r = client.put(f"/api/chats/{cid}/reference", json={"project_id": pid}, headers=h).json()
    assert (r["style_id"], r["project_id"]) == (None, pid)


def test_a_removed_project_is_not_used(client, admin_token, user_token):
    fake = client.app.state.llm = FakeLlm()
    _provider(client, admin_token)
    h, cid = bearer(user_token), _chat(client, user_token)["id"]
    pid = _project(client, user_token, {"colors": [{"name": "primary", "hex": "#0A4D8C"}]})
    client.put(f"/api/chats/{cid}/reference", json={"project_id": pid}, headers=h)
    client.delete(f"/api/projects/{pid}", headers=h)
    client.post("/api/generate-ui", json={"chat_id": cid, "prompt": "A login screen"}, headers=h)
    assert "No reference project is selected" in fake.calls[0][0]["content"]


def test_refreshing_a_profile_keeps_my_choices(client, admin_token, user_token):
    h = bearer(user_token)
    pid = _project(client, user_token, {"widgets": [{"name": "OldCard", "uses": 1, "reuse": True}, {"name": "Gone", "reuse": True}]})
    client.patch(f"/api/projects/{pid}/widgets/OldCard", json={"reuse": False}, headers=h)
    fresh = {"colors": [{"name": "primary", "hex": "#0A4D8C"}], "scanned_files": 7,
             "widgets": [{"name": "OldCard", "uses": 5, "reuse": True}, {"name": "New", "reuse": True}, {"name": "Newer", "reuse": True}]}
    r = client.put(f"/api/projects/{pid}/profile", json={"profile": fresh, "state_management": "GetX"}, headers=h).json()
    assert (r["id"], r["widget_count"], r["state_management"]) == (pid, 3, "GetX")
    saved = client.get(f"/api/projects/{pid}/profile", headers=h).json()
    assert [(w["name"], w["reuse"]) for w in saved["widgets"]] == [("OldCard", False), ("New", True), ("Newer", True)]
    assert saved["colors"] == fresh["colors"] and saved["widgets"][0]["uses"] == 5
    assert client.put(f"/api/projects/{pid}/profile", json={"profile": {}}, headers=bearer(admin_token)).status_code == 404


def test_restoring_a_revision_is_kept_and_the_next_change_builds_on_it(client, admin_token, user_token):
    seen = []

    def llm(provider, messages, temperature):
        seen.append(str(messages))
        return f"Done.\n```html\n<!DOCTYPE html><html><body>screen {len(seen)}</body></html>\n```", {}

    client.app.state.llm = llm
    _provider(client, admin_token)
    chat = _chat(client, user_token)
    for text in ("a loan form", "make it blue"):
        assert client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": text}, headers=bearer(user_token)).status_code == 200
    url = f"/api/chats/{chat['id']}"
    r = client.post(f"{url}/restore", json={"revision": "A"}, headers=bearer(user_token))
    assert r.status_code == 200 and (r.json()["id"], r.json()["note"]) == ("C", "Restored REV A") and "screen 1" in r.json()["html"]
    assert [x["id"] for x in client.get(url, headers=bearer(user_token)).json()["revisions"]] == ["A", "B", "C"]
    client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "add a button"}, headers=bearer(user_token))
    assert "screen 1" in seen[-1] and "screen 2" not in seen[-1]
    assert client.post(f"{url}/restore", json={"revision": "Z"}, headers=bearer(user_token)).status_code == 404
    assert client.post(f"{url}/restore", json={"revision": "A"}, headers=bearer(admin_token)).status_code == 404


def _probe(monkeypatch, models, chat):
    """Runs the connection test against a made-up model server."""
    import httpx

    from app.models import LlmProviderRow
    from app.services import llm_client

    monkeypatch.setattr(httpx, "get", lambda url, **_: httpx.Response(*models, request=httpx.Request("GET", url)))
    asked = []

    def post(url, json, **_):
        asked.append(json)
        return httpx.Response(*chat, request=httpx.Request("POST", url))

    monkeypatch.setattr(httpx, "post", post)
    p = LlmProviderRow(kind="vllm", base_url="http://10.0.0.9/v1", model="qwen4", settings_json={"max_output_tokens": 8192, "timeout_seconds": 600})
    r = llm_client.probe(p)
    assert p.settings_json == {"max_output_tokens": 8192, "timeout_seconds": 600}
    return r, asked


def _json(status, body):
    import json as j

    return status, {"content-type": "application/json"}, j.dumps(body).encode()


LISTED = _json(200, {"data": [{"id": "qwen4"}]})
ANSWER = _json(200, {"choices": [{"message": {"content": "OK"}}]})


def test_the_connection_test_really_asks_the_model(monkeypatch):
    import httpx

    real = httpx.Response
    monkeypatch.setattr(httpx, "Response", lambda s, h=None, c=None, **k: real(s, headers=h, content=c, **k))
    r, asked = _probe(monkeypatch, LISTED, ANSWER)
    assert r["ok"] and r["model_found"] and "answered" in r["message"]
    assert len(asked) == 1 and asked[0]["max_tokens"] <= 16

    r, _ = _probe(monkeypatch, LISTED, _json(500, {"error": "out of memory"}))
    assert not r["ok"] and "out of memory" in r["message"] and r["models"] == ["qwen4"]

    r, _ = _probe(monkeypatch, _json(404, {}), ANSWER)  # a gateway without a model list
    assert r["ok"] and r["model_found"]

    r, asked = _probe(monkeypatch, _json(401, {}), ANSWER)
    assert not r["ok"] and "key" in r["message"] and asked == []

    r, _ = _probe(monkeypatch, _json(200, {"data": [{"id": "other"}]}), _json(404, {"error": "no such model"}))
    assert r["ok"] and not r["model_found"] and r["models"] == ["other"]  # the address is right: pick one of these
