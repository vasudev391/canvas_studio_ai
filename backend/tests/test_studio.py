from datetime import timedelta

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
    for _ in range(2):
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


def test_user_cannot_write_provider_403(client, user_token):
    r = client.post("/api/llm/providers", json={"name": "x", "kind": "vllm", "base_url": "http://x", "model": "m"}, headers=bearer(user_token))
    assert r.status_code == 403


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
    chat = _chat(client, user_token)
    r = client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "x", "provider_id": other, "files": []}, headers=bearer(user_token))
    assert r.status_code == 403
    assert r.json()["detail"] == "Your account can't use this AI model. Ask an admin."
    r = client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "x", "provider_id": allowed, "files": []}, headers=bearer(user_token))
    assert r.status_code == 200
