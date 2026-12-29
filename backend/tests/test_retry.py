"""Retry: a request that failed is asked again without leaving the message, or
the error, in the chat twice."""

import json

from .conftest import bearer
from .test_plan import PLAN, PNG, SeqLlm, _vision
from .test_studio import HTML_ANSWER, FakeLlm, _chat, _provider

FILES = [{"name": "brd.txt", "mime": "text/plain", "text": "Fields: PAN"}, {"name": "s.png", "mime": "image/png", "data_url": PNG}]


def _post(client, token, path, chat, prompt="A login screen", **more):
    return client.post(path, json={"chat_id": chat["id"], "prompt": prompt, "files": [], **more}, headers=bearer(token))


def _messages(client, token, chat):
    return client.get(f"/api/chats/{chat['id']}", headers=bearer(token)).json()["messages"]


def test_retrying_a_build_replaces_the_failed_answer(client, admin_token, user_token):
    client.app.state.llm = FakeLlm(fail=True)
    _vision(client, admin_token)
    chat = _chat(client, user_token)
    assert _post(client, user_token, "/api/generate-ui", chat, files=FILES).status_code == 502

    fake = client.app.state.llm = FakeLlm()
    r = _post(client, user_token, "/api/generate-ui", chat, retry=True)  # after a refresh the app no longer has the files
    assert r.status_code == 200, r.text
    assert "Fields: PAN" in str(fake.calls[0]) and PNG in str(fake.calls[0])
    saved = _messages(client, user_token, chat)
    assert [(m["sender"], m["error"]) for m in saved] == [("user", False), ("ai", False)]
    assert [a["name"] for a in saved[0]["attachments"]] == ["brd.txt", "s.png"]


def test_retrying_a_plan_asks_once_and_keeps_the_files(client, admin_token, user_token):
    fake = client.app.state.llm = SeqLlm(["no plan here", json.dumps(PLAN), HTML_ANSWER])
    _vision(client, admin_token)
    chat = _chat(client, user_token)
    assert _post(client, user_token, "/api/plan-ui", chat, "Loan form", files=FILES).status_code == 502
    r = _post(client, user_token, "/api/plan-ui", chat, "Loan form", files=FILES, retry=True)
    assert r.status_code == 200, r.text
    asked = fake.calls[1][1]["content"]
    assert asked[0]["text"].count("Loan form") == 1
    assert str(asked).count(PNG) == 1
    saved = _messages(client, user_token, chat)
    assert [m["sender"] for m in saved] == ["user", "ai"]
    assert len(saved[0]["attachments"]) == 2

    r = _post(client, user_token, "/api/generate-ui", chat, "", plan_message_id=r.json()["message_id"])
    assert r.status_code == 200, r.text
    assert "Fields: PAN" in str(fake.calls[2])


def test_retrying_an_approved_plan(client, admin_token, user_token):
    client.app.state.llm = SeqLlm([json.dumps(PLAN)])
    _provider(client, admin_token)
    chat = _chat(client, user_token)
    plan = _post(client, user_token, "/api/plan-ui", chat, "Loan form").json()["message_id"]
    client.app.state.llm = FakeLlm(fail=True)
    assert _post(client, user_token, "/api/generate-ui", chat, "", plan_message_id=plan, answers=["Web"]).status_code == 502
    client.app.state.llm = FakeLlm()
    assert _post(client, user_token, "/api/generate-ui", chat, "", plan_message_id=plan, answers=["Web"], retry=True).status_code == 200
    assert [m["sender"] for m in _messages(client, user_token, chat)] == ["user", "ai", "user", "ai"]


def test_retry_never_removes_anything_else(client, admin_token, user_token):
    """The request may have failed before the server saved it."""
    client.app.state.llm = FakeLlm(fail=True)
    _provider(client, admin_token)
    chat = _chat(client, user_token)
    _post(client, user_token, "/api/generate-ui", chat, "Old request")
    client.app.state.llm = FakeLlm()
    assert _post(client, user_token, "/api/generate-ui", chat, "Other request", retry=True).status_code == 200
    client.app.state.llm = FakeLlm(HTML_ANSWER.replace("Login", "Sign in"))
    assert _post(client, user_token, "/api/generate-ui", chat, "Other request", retry=True).status_code == 200  # nothing failed
    assert [m["text"] for m in _messages(client, user_token, chat) if m["sender"] == "user"] == ["Old request", "Other request", "Other request"]
    assert len(_messages(client, user_token, chat)) == 6
