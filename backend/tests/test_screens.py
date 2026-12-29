"""Several SRS files: a summary of each, one list of screens, and after the yes
the screens are built one by one into one prototype."""

import json
import threading
import time

import pytest
from sqlalchemy import select

from app.models import Message, Revision, UsageEvent
from app.routers.studio import APPROVED, _for_screen
from app.schemas.studio import FileIn
from app.services import running
from app.services.llm_client import clean_plan, one_screen, plan_text

from .conftest import bearer
from .test_page_edits import BUILT, edit
from .test_plan import SeqLlm
from .test_studio import _chat, _provider

PLAN = {
    "summary": "A loan app for partners.",
    "files": [{"name": "Login.docx", "summary": "Sign in with OTP"}, {"name": "Loan.docx", "summary": "Form and EMI"}],
    "screens": [
        {"name": "Login", "purpose": "Sign in", "from": "Login.docx"},
        {"name": "Loan form", "purpose": "Pick an amount", "from": "Loan.docx"},
        {"name": "EMI table", "purpose": "See the EMI", "from": "Loan.docx"},
    ],
}
FILES = [{"name": "Login.docx", "mime": "text/plain", "text": "LOGIN RULES"}, {"name": "Loan.docx", "mime": "text/plain", "text": "LOAN RULES"}]


def adds(name):
    return f"Added {name}.\n" + edit("</body></html>", f"<section>{name}</section>\n</body></html>")


class Room:
    def __init__(self, client, session, admin, user):
        self.client, self.session, self.head = client, session, bearer(user)
        _provider(client, admin)
        self.id = _chat(client, user)["id"]

    def post(self, path, *answers, **body):
        self.llm = SeqLlm(answers)
        self.client.app.state.llm = self.llm
        return self.client.post(f"/api/{path}", json={"chat_id": self.id, "prompt": "", **body}, headers=self.head)

    def plan(self, plan=PLAN, files=FILES, prompt="Make these", **body):
        r = self.post("plan-ui", json.dumps(plan), prompt=prompt, files=files, **body)
        assert r.status_code == 200, r.text
        return r.json()

    def build(self, message_id, *answers, **body):
        return self.post("generate-ui", *answers, plan_message_id=message_id, **body)

    def chat(self):
        return self.client.get(f"/api/chats/{self.id}", headers=self.head).json()

    def uses(self):
        self.session.expire_all()
        return len(self.session.scalars(select(UsageEvent).where(UsageEvent.kind == "generate", UsageEvent.success.is_(True))).all())


@pytest.fixture()
def room(client, session, admin_token, user_token):
    return Room(client, session, admin_token, user_token)


# ---------------------------------------------------------------- the plan


def test_the_plan_says_what_each_file_is_and_where_each_screen_comes_from(room):
    plan = room.plan()["plan"]
    assert plan["files"] == PLAN["files"]
    assert [s["from"] for s in plan["screens"]] == ["Login.docx", "Loan.docx", "Loan.docx"]
    assert "Loan form (from Loan.docx) – Pick an amount" in plan_text(plan)


def test_a_file_the_ai_forgot_is_not_hidden(room):
    plan = room.plan({**PLAN, "files": PLAN["files"][:1]})["plan"]
    assert [f["name"] for f in plan["files"]] == ["Login.docx", "Loan.docx"]
    assert "didn't say" in plan["files"][1]["summary"]


def test_one_file_or_none_needs_no_list(room):
    assert room.plan({**PLAN, "files": []}, files=FILES[:1])["plan"]["files"] == []


def test_up_to_20_screens():
    assert len(clean_plan({"summary": "x", "screens": [{"name": f"S{i}"} for i in range(30)]})["screens"]) == 20


# ------------------------------------------------------------ one by one


def test_the_screens_are_built_one_by_one_into_one_page(room):
    p = room.plan()
    r = room.build(p["message_id"], BUILT, adds("Loan form"), adds("EMI table"))
    assert r.status_code == 200, r.text
    html = r.json()["revision"]["html"]
    assert "<h1>Login</h1>" in html and "<section>Loan form</section>" in html and "<section>EMI table</section>" in html
    assert "3 screens" in r.json()["reply"]
    chat = room.chat()
    assert [x["id"] for x in chat["revisions"]] == ["A"]
    assert chat["messages"][-1]["revision"] == "A" and chat["messages"][-3]["plan"]["status"] == "approved"
    assert room.uses() == 1


def test_each_request_is_about_one_screen_and_has_only_its_file(room):
    p = room.plan()
    room.build(p["message_id"], BUILT, adds("Loan form"), adds("EMI table"))
    first, second, _ = [c[-1]["content"] for c in room.llm.calls]
    assert "only this screen: Login" in first and "LOGIN RULES" in first and "LOAN RULES" not in first
    assert "only this screen: Loan form" in second and "LOAN RULES" in second and "LOGIN RULES" not in second
    assert "<h1>Login</h1>" in second  # the page so far


def test_the_files_of_a_screen():
    def f(name, text="x"):
        return FileIn(name=name, text=text) if text else FileIn(name=name, mime="image/png", data_url="data:image/png;base64,AA==")

    book, tab, other, photo = f("Loan.xlsx"), f("Loan.xlsx – EMI.png", None), f("Login.docx"), f("look.png", None)
    every = [book, tab, other, photo]
    assert _for_screen(every, "Loan.xlsx") == [book, tab, photo]
    assert _for_screen(every, "Loan, tab EMI") == [book, tab, photo]
    assert _for_screen(every, "login.docx") == [other, photo]
    assert _for_screen(every, "") == every and _for_screen(every, "something else") == every


def test_new_screens_join_the_page_that_is_there(room):
    room.post("generate-ui", BUILT, prompt="Login page")
    p = room.plan({**PLAN, "screens": PLAN["screens"][1:]}, files=FILES[1:])
    r = room.build(p["message_id"], adds("Loan form"), adds("EMI table"))
    assert "<h1>Login</h1>" in r.json()["revision"]["html"] and r.json()["revision"]["id"] == "B"


def test_one_screen_is_built_as_before(room):
    p = room.plan({**PLAN, "screens": PLAN["screens"][:1]})
    assert room.build(p["message_id"], BUILT).status_code == 200
    assert len(room.llm.calls) == 1


# ------------------------------------------------- when a screen goes wrong


class Broken(SeqLlm):
    def __call__(self, *a):
        if self.answers[0] is None:
            self.answers.pop(0)
            raise RuntimeError("The model server is off")
        return super().__call__(*a)


def test_finished_screens_stay_and_resend_goes_on_from_there(room):
    p = room.plan()
    room.client.app.state.llm = Broken([BUILT, adds("Loan form"), None])
    r = room.client.post("/api/generate-ui", json={"chat_id": room.id, "prompt": "", "plan_message_id": p["message_id"]}, headers=room.head)
    assert r.status_code == 502
    assert "2 of 3 screens are ready" in r.json()["detail"] and "EMI table" in r.json()["detail"] and "server is off" in r.json()["detail"]
    chat = room.chat()
    assert "<section>Loan form</section>" in chat["revisions"][-1]["html"]
    plan = [m["plan"] for m in chat["messages"] if m["plan"]][0]
    assert plan["status"] == "waiting" and plan["built"] == [0, 1]
    assert room.uses() == 1

    r = room.build(p["message_id"], adds("EMI table"), retry=True)
    assert r.status_code == 200, r.text
    assert len(room.llm.calls) == 1
    html = r.json()["revision"]["html"]
    assert "<section>Loan form</section>" in html and "<section>EMI table</section>" in html
    assert room.uses() == 1  # one build, one use
    assert not [m for m in room.chat()["messages"] if m["error"]]


def test_going_on_works_when_the_daily_limit_is_used_up(room, monkeypatch):
    p = room.plan()
    room.client.app.state.llm = Broken([BUILT, None])
    room.client.post("/api/generate-ui", json={"chat_id": room.id, "prompt": "", "plan_message_id": p["message_id"]}, headers=room.head)
    from app.services import limits

    old = limits.usage_for
    monkeypatch.setattr(limits, "usage_for", lambda *a, **k: (lambda s: setattr(s, "day_limit", 1) or s)(old(*a, **k)))
    assert room.post("generate-ui", BUILT, prompt="Another page please").status_code == 429
    assert room.build(p["message_id"], adds("Loan form"), adds("EMI table"), retry=True).status_code == 200


def test_nothing_built_is_not_counted_and_starts_again(room):
    p = room.plan()
    assert room.build(p["message_id"], "Sorry, I can't.").status_code == 502
    assert room.uses() == 0 and room.chat()["revisions"] == []
    assert room.build(p["message_id"], BUILT, adds("Loan form"), adds("EMI table"), retry=True).status_code == 200


def test_after_undo_the_missing_screens_are_built_again(room):
    room.post("generate-ui", BUILT, prompt="Login page")
    p = room.plan({**PLAN, "screens": PLAN["screens"][1:]}, files=FILES[1:])
    room.client.app.state.llm = Broken([adds("Loan form"), None])
    room.client.post("/api/generate-ui", json={"chat_id": room.id, "prompt": "", "plan_message_id": p["message_id"]}, headers=room.head)
    room.client.post(f"/api/chats/{room.id}/restore", json={"revision": "A"}, headers=room.head)
    r = room.build(p["message_id"], adds("Loan form"), adds("EMI table"))
    assert r.status_code == 200 and "<section>Loan form</section>" in r.json()["revision"]["html"]


# ------------------------------------------------------ progress and stop


class Slow(SeqLlm):
    """Waits before the answer number [at] until it is let go."""

    def __init__(self, answers, at):
        super().__init__(answers)
        self.at, self.reached, self.go = at, threading.Event(), threading.Event()

    def __call__(self, *a):
        if len(self.calls) == self.at:
            self.reached.set()
            assert self.go.wait(10)
        return super().__call__(*a)


def _in_background(room, llm, path="generate-ui", **body):
    room.client.app.state.llm = llm
    out = {}

    def go():
        out["r"] = room.client.post(f"/api/{path}", json={"chat_id": room.id, "prompt": "", **body}, headers=room.head)

    t = threading.Thread(target=go)
    t.start()
    assert llm.reached.wait(10)
    return t, out


def test_the_app_can_ask_how_far_it_is(room):
    p = room.plan()
    assert room.client.get(f"/api/chats/{room.id}/progress", headers=room.head).json() == {"working": False}
    llm = Slow([BUILT, adds("Loan form"), adds("EMI table")], at=1)
    t, _ = _in_background(room, llm, plan_message_id=p["message_id"])
    try:
        now = room.client.get(f"/api/chats/{room.id}/progress", headers=room.head).json()
        assert now["working"] and now["kind"] == "build"
        assert now["screens"] == [{"name": "Login", "state": "done"}, {"name": "Loan form", "state": "building"}, {"name": "EMI table", "state": "waiting"}]
        assert "<h1>Login</h1>" in now["revision"]["html"]
        assert room.client.get(f"/api/chats/{room.id}/progress?seen=1", headers=room.head).json()["revision"] is None
    finally:
        llm.go.set()
        t.join(10)
    assert room.client.get(f"/api/chats/{room.id}/progress", headers=room.head).json() == {"working": False}


def test_stop_lets_go_at_once_and_keeps_what_is_finished(room):
    p = room.plan()
    llm = Slow([BUILT, adds("Loan form")], at=1)
    t, out = _in_background(room, llm, plan_message_id=p["message_id"])
    try:
        assert room.client.post(f"/api/chats/{room.id}/stop", headers=room.head).json() == {"stopped": True}
        t.join(5)
        assert not t.is_alive()
        assert out["r"].status_code == 409 and out["r"].json()["detail"].startswith("You stopped") and "1 of 3" in out["r"].json()["detail"]
        assert any(j.chat_id is None for j in running._jobs)  # the model is still busy with it
    finally:
        llm.go.set()
        t.join(10)
    for _ in range(50):
        if not running._jobs:
            break
        time.sleep(0.02)
    assert running._jobs == []
    chat = room.chat()
    assert chat["messages"][-1]["error"] and chat["revisions"][-1]["html"].count("<section") == 1
    assert room.build(p["message_id"], adds("Loan form"), adds("EMI table"), retry=True).status_code == 200


def test_stop_works_for_a_plan_too(room):
    llm = Slow([json.dumps(PLAN)], at=0)
    t, out = _in_background(room, llm, path="plan-ui", prompt="Make these")
    room.client.post(f"/api/chats/{room.id}/stop", headers=room.head)
    t.join(5)
    llm.go.set()
    assert out["r"].status_code == 409 and out["r"].json()["detail"] == "You stopped this."
    assert room.chat()["messages"][-1]["text"] == "You stopped this."


def test_nobody_else_can_look_or_stop(room, admin_token):
    for call in (room.client.get(f"/api/chats/{room.id}/progress", headers=bearer(admin_token)), room.client.post(f"/api/chats/{room.id}/stop", headers=bearer(admin_token))):
        assert call.status_code == 404


def test_work_ended_by_a_restart_can_be_sent_again(room):
    p = room.plan()
    m = room.session.get(Message, p["message_id"])
    m.plan_json = {**m.plan_json, "status": "approved"}
    room.session.add(Message(chat_id=room.id, sender="user", text=APPROVED))
    room.session.commit()

    running.end_interrupted(room.session)
    running.end_interrupted(room.session)  # nothing left to do
    chat = room.chat()
    assert chat["messages"][-1]["error"] and "restarted" in chat["messages"][-1]["text"] and len(chat["messages"]) == 4
    assert room.build(p["message_id"], BUILT, adds("Loan form"), adds("EMI table"), retry=True).status_code == 200


def test_a_restart_right_after_the_last_screen(room):
    p = room.plan()
    room.build(p["message_id"], BUILT, adds("Loan form"), adds("EMI table"))
    room.session.expire_all()
    done = room.session.scalar(select(Message).where(Message.revision_id.is_not(None)))
    room.session.delete(done)
    room.session.commit()
    running.end_interrupted(room.session)
    r = room.build(p["message_id"], retry=True)
    assert r.status_code == 200 and r.json()["revision"]["id"] == "A" and room.llm.calls == []


# --------------------------------------------------- edit the last message


def test_an_edited_change_starts_from_the_screen_before_it(room):
    room.post("generate-ui", BUILT, prompt="Login page")
    room.post("generate-ui", edit("  <h1>Login</h1>", "  <h1>Sign in</h1>"), prompt="Title: Sign in")
    r = room.post("generate-ui", edit("  <h1>Login</h1>", "  <h1>Welcome</h1>"), prompt="Title: Welcome", edit="Title: Sign in")
    assert r.status_code == 200, r.text
    assert "<h1>Welcome</h1>" in r.json()["revision"]["html"]
    chat = room.chat()
    assert [m["text"] for m in chat["messages"] if m["sender"] == "user"] == ["Login page", "Title: Welcome"]
    assert [(x["id"], x["alternative"]) for x in chat["revisions"]] == [("A", False), ("B", True), ("C", False)]


def test_an_edited_request_keeps_its_files_and_gets_a_new_plan(room):
    room.plan(prompt="Make these")
    room.plan(prompt="Make only Login", files=[], edit="Make these")
    assert "LOGIN RULES" in room.llm.calls[0][-1]["content"] and "Make these" not in room.llm.calls[0][-1]["content"]
    chat = room.chat()
    assert len(chat["messages"]) == 2 and len(chat["messages"][0]["attachments"]) == 2


def test_an_approval_cannot_be_edited(room):
    p = room.plan()
    room.build(p["message_id"], BUILT, adds("Loan form"), adds("EMI table"))
    assert room.post("generate-ui", BUILT, prompt="Something else", edit=APPROVED).status_code == 409
    assert len(room.chat()["messages"]) == 4 and room.session.scalar(select(Revision)).label == "A"


def test_editing_a_message_that_never_arrived_replaces_no_other(room):
    room.post("generate-ui", BUILT, prompt="Login page")
    room.post("generate-ui", edit("  <h1>Login</h1>", "  <h1>Hi</h1>"), prompt="Say hi", edit="Lost on the way")
    assert [m["text"] for m in room.chat()["messages"] if m["sender"] == "user"] == ["Login page", "Say hi"]


def test_the_first_request_asks_for_one_app():
    text = one_screen(clean_plan(PLAN), 0, [])
    assert "Loan form, EMI table" in text and "data-screen" in text
