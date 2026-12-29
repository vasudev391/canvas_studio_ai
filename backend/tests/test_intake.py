"""Nothing is built from a greeting, an unclear request or an unreadable file,
and one person's running model never blocks anyone's saving."""

import json
import threading

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import sessionmaker

from app.db import Base, make_engine
from app.main import create_app
from app.models import LlmProviderRow, Revision
from app.schemas.studio import FileIn
from app.seed import run as seed
from app.services import intake, llm_client
from tests.conftest import USER_EMAIL, USER_PW, bearer, login
from tests.test_plan import PLAN, PNG, SeqLlm, _vision
from tests.test_studio import HTML_ANSWER, _chat, _provider


def ask(client, token, chat, prompt, files=()):
    r = client.post("/api/plan-ui", json={"chat_id": chat["id"], "prompt": prompt, "files": list(files)}, headers=bearer(token))
    assert r.status_code == 200, r.text
    return r.json()


@pytest.mark.parametrize("text", ["hello world", "Hi!", "  test 123 ", "???", "", "good morning", "asdf"])
def test_small_talk(text):
    assert intake.small_talk(text)


@pytest.mark.parametrize("text", ["login", "Login screen", "test results page for a lab", "hello screen", "लॉगिन स्क्रीन", "yes", "dark mode"])
def test_not_small_talk(text):
    assert not intake.small_talk(text)


def test_hello_world_gets_an_answer_and_no_model_call(client, session, admin_token, user_token):
    fake = client.app.state.llm = SeqLlm([])
    _provider(client, admin_token)
    chat = _chat(client, user_token)
    r = ask(client, user_token, chat, "hello world")
    assert r["plan"] is None and "What screen would you like" in r["reply"]
    g = client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "hello world"}, headers=bearer(user_token)).json()
    assert g["revision"] is None
    assert fake.calls == [] and session.scalar(select(Revision)) is None
    msgs = client.get(f"/api/chats/{chat['id']}", headers=bearer(user_token)).json()["messages"]
    assert [m["sender"] for m in msgs] == ["user", "ai", "user", "ai"] and not any(m["error"] or m["plan"] for m in msgs)


@pytest.mark.parametrize("answer, shown", [
    ({"kind": "unclear", "reply": "Is this for partners or clients?"}, "Is this for partners or clients?"),
    ({"kind": "Other", "summary": "The user sent a greeting."}, intake.UNCLEAR),
])
def test_the_model_can_ask_instead_of_planning(client, admin_token, user_token, answer, shown):
    client.app.state.llm = SeqLlm([json.dumps(answer)])
    _provider(client, admin_token)
    r = ask(client, user_token, _chat(client, user_token), "make it for my company")
    assert r["plan"] is None and r["reply"] == shown


def test_the_model_sees_its_own_questions(client, admin_token, user_token):
    fake = client.app.state.llm = SeqLlm([json.dumps({"kind": "unclear", "reply": "Which screen of the app?"}), json.dumps(PLAN)])
    _provider(client, admin_token)
    chat = _chat(client, user_token)
    ask(client, user_token, chat, "hello")
    ask(client, user_token, chat, "I have a mutual fund app")
    assert ask(client, user_token, chat, "the first one people see")["plan"]
    sent = fake.calls[1][1]["content"]
    assert sent.index("User: I have a mutual fund app") < sent.index("You: Which screen of the app?") < sent.index("latest message: the first one people see")
    assert "NJ Canvas AI, and I design" not in sent  # small talk is left out


@pytest.mark.parametrize("text, waiting, start, end", [
    ("hello", False, "Hello!", "requirements document."),
    ("how are you", False, "I'm doing well", "requirements document."),
    ("thanks", True, "You're welcome!", "what to change."),
    ("test 123", False, "I'm here", "requirements document."),
])
def test_small_talk_gets_a_fitting_answer(text, waiting, start, end):
    reply = intake.small_talk_reply(text, waiting)
    assert reply.startswith(start) and reply.endswith(end)


def test_replies_keep_the_first_request_and_its_files(client, admin_token, user_token):
    fake = client.app.state.llm = SeqLlm([json.dumps({"kind": "unclear", "reply": "For whom?"}), json.dumps(PLAN), json.dumps({**PLAN, "summary": "With EMI."}), HTML_ANSWER])
    _vision(client, admin_token)
    chat = _chat(client, user_token)
    ask(client, user_token, chat, "Build from this", [{"name": "srs.txt", "mime": "text/plain", "text": "Amount, tenure."}, {"name": "s.png", "mime": "image/png", "data_url": PNG}])
    ask(client, user_token, chat, "hello")  # small talk is not part of the request
    ask(client, user_token, chat, "For partners")
    last = ask(client, user_token, chat, "Add an EMI table")
    sent = fake.calls[2][1]["content"]
    assert "Build from this" in sent[0]["text"] and "For partners" in sent[0]["text"] and "Amount, tenure." in sent[0]["text"]
    assert "Your last plan" in sent[0]["text"] and "Which platform first?" in sent[0]["text"] and "hello" not in sent[0]["text"].lower()
    assert sum(p["type"] == "image_url" for p in sent) == 1

    r = client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "", "plan_message_id": last["message_id"]}, headers=bearer(user_token))
    assert r.json()["revision"]["id"] == "A"
    built = fake.calls[3][1]["content"]
    assert all(x in built[0]["text"] for x in ("Build from this", "For partners", "Add an EMI table", "Amount, tenure.", "With EMI."))
    assert sum(p["type"] == "image_url" for p in built) == 1


def test_files_that_cant_be_used():
    scan, img = FileIn(name="scan.pdf"), FileIn(name="a.png", mime="image/png", data_url=PNG)
    assert "scan.pdf" in intake.cant_read([scan], True, "Build this")
    assert "can't look at images" in intake.cant_read([img], False, "Recreate this screen")
    assert intake.cant_read([img], False, "Login page with OTP, like this") is None
    assert intake.cant_read([img], True, "Recreate this screen") is None


def test_long_documents_leave_room_for_the_answer():
    """The instructions, the documents, a first part of the answer and the rest of it."""
    for context, answer in ((16384, 4096), (32768, 8192), (128000, 16800)):
        p = LlmProviderRow(kind="vllm", settings_json={"context_window": context, "max_output_tokens": answer})
        assert 6000 < llm_client.doc_chars(p) <= (context - 2 * answer) * 3
    assert llm_client.doc_chars(LlmProviderRow(kind="ollama", settings_json={})) >= 6000
    assert llm_client.doc_chars(p) > 250000  # 128,000 tokens are really used


@pytest.mark.parametrize("path", ["/api/plan-ui", "/api/generate-ui"])
def test_others_can_save_while_the_model_works(settings, tmp_path, path):
    """On a real SQLite file: this failed with "database is locked"."""
    engine = make_engine(f"sqlite:///{tmp_path}/s.db")
    Base.metadata.create_all(engine)
    with sessionmaker(engine)() as s:
        seed(s, settings)
        s.add(LlmProviderRow(name="q", kind="ollama", base_url="http://x", model="q", is_active=True, settings_json={}))
        s.commit()
    app = create_app(settings, engine)
    working, finish = threading.Event(), threading.Event()

    def slow(*_):
        working.set()
        assert finish.wait(20)
        return (json.dumps(PLAN) if path.endswith("plan-ui") else HTML_ANSWER), {}

    app.state.llm = slow
    with TestClient(app) as c:
        token = login(c, USER_EMAIL, USER_PW).json()["access"]
        first = _chat(c, token, "First")
        got = []
        t = threading.Thread(target=lambda: got.append(c.post(path, json={"chat_id": first["id"], "prompt": "Loan form"}, headers=bearer(token))))
        t.start()
        assert working.wait(10)
        try:
            second = c.post("/api/chats", json={"title": "Second", "input": "prompt"}, headers=bearer(token))
        finally:
            finish.set()
            t.join(20)
    assert second.status_code == 200, second.text
    assert got[0].status_code == 200


def test_requests_wait_their_turn(monkeypatch):
    import httpx

    now, most, lock = 0, 0, threading.Lock()

    def post(*_, **__):
        nonlocal now, most
        with lock:
            now += 1
            most = max(most, now)
        threading.Event().wait(0.05)
        with lock:
            now -= 1
        return httpx.Response(200, json={"message": {"content": "ok"}})

    monkeypatch.setattr(httpx, "post", post)
    p = LlmProviderRow(name="q", kind="ollama", base_url="http://10.0.0.9/v1", model="q", settings_json={})
    ts = [threading.Thread(target=llm_client.complete, args=(p, [], 0.1)) for _ in range(4)]
    [t.start() for t in ts], [t.join() for t in ts]
    assert most == 1


CUT = 'I made the button green.\n```html\n<!DOCTYPE html>\n<html><head><style>body { color: #1'


def test_a_cut_off_answer_says_so_and_keeps_the_plan_open(client, session, admin_token, user_token):
    """The model server refuses to go on, for example because the page is too long for it."""
    client.app.state.llm = llm = SeqLlm([json.dumps(PLAN), CUT])
    _provider(client, admin_token)
    chat = _chat(client, user_token)
    plan = ask(client, user_token, chat, "Build the loan screen")

    def build(**body):
        return client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "", **body}, headers=bearer(user_token))

    r = build(plan_message_id=plan["message_id"])
    assert r.status_code == 502 and r.json()["detail"] == llm_client.CUT_OFF
    msgs = client.get(f"/api/chats/{chat['id']}", headers=bearer(user_token)).json()["messages"]
    assert msgs[-1]["text"] == llm_client.CUT_OFF and msgs[-1]["error"]
    llm.answers = [HTML_ANSWER]
    assert build(plan_message_id=plan["message_id"]).json()["revision"]  # a second yes works
    llm.answers = [CUT]
    assert build(prompt="make the button green").status_code == 502
    assert len(session.scalars(select(Revision)).all()) == 1


@pytest.mark.parametrize("answer, cut", [
    (CUT, True), ("<html><body>", True), (HTML_ANSWER, False), ("Which button do you mean?", False),
    ("```html\n<!DOCTYPE html><html><body></body></html>", False),
])
def test_cut_off(answer, cut):
    assert llm_client.cut_off(answer) is cut
