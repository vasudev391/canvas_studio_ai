"""Things that made the app slow, measured by what is sent and asked, not by the clock."""

from sqlalchemy import event, select

from app.models import Chat, Message, Revision, User
from tests.conftest import USER_EMAIL, bearer

HTML = "<html>" + "<p>row</p>" * 500 + "</html>"


def _fill(session, chats):
    uid = session.scalar(select(User.id).where(User.email == USER_EMAIL))
    for i in range(chats):
        c = Chat(user_id=uid, title=f"Chat {i}")
        session.add(c)
        session.flush()
        for label in "AB":
            session.add(Revision(chat_id=c.id, label=label, html=HTML + label, created_by=uid))
            session.add(Message(chat_id=c.id, sender="ai", text=f"Built {label}", revision_id=label))
    session.commit()
    return uid


def test_the_chat_list_leaves_the_screens_out_when_asked(client, session, user_token):
    _fill(session, 1)
    c = client.get("/api/chats?screens=false", headers=bearer(user_token)).json()["chats"][0]
    assert c["partial"] is True
    assert [r["id"] for r in c["revisions"]] == ["A", "B"] and all("html" not in r for r in c["revisions"])
    assert [r["size"] for r in c["revisions"]] == [len(HTML) + 1] * 2
    assert [m["text"] for m in c["messages"]] == ["Built A", "Built B"]  # history searches these

    full = client.get(f"/api/chats/{c['id']}", headers=bearer(user_token)).json()
    assert "partial" not in full and full["revisions"][1]["html"] == HTML + "B"


def test_an_app_opened_before_the_update_still_gets_everything(client, session, user_token):
    _fill(session, 1)
    assert client.get("/api/chats", headers=bearer(user_token)).json()["chats"][0]["revisions"][0]["html"] == HTML + "A"


def test_the_chat_list_asks_the_database_the_same_few_questions_for_any_number(client, session, engine, user_token):
    seen = []
    event.listen(engine, "before_cursor_execute", lambda *a: seen.append(a[2]))

    def asked():
        seen.clear()
        assert client.get("/api/chats?screens=false", headers=bearer(user_token)).status_code == 200
        return len(seen)

    _fill(session, 2)
    few = asked()
    _fill(session, 20)
    assert asked() == few


def test_big_answers_are_compressed(client, session, user_token):
    _fill(session, 1)
    r = client.get("/api/chats", headers={**bearer(user_token), "Accept-Encoding": "gzip"})
    assert r.headers["content-encoding"] == "gzip" and r.json()["chats"]


def test_ollama_keeps_the_model_loaded_between_messages(monkeypatch):
    import httpx

    from app.models import LlmProviderRow
    from app.services import llm_client

    sent = {}

    def post(url, json, **_):
        sent.update(json)
        return httpx.Response(200, json={"message": {"content": "ok"}})

    monkeypatch.setattr(httpx, "post", post)
    llm_client.complete(LlmProviderRow(kind="ollama", base_url="http://localhost:11434/v1", model="q", settings_json={}), [{"role": "user", "content": "hi"}], 0.1)
    assert sent["keep_alive"] == "30m"


def test_the_admin_lists_ask_the_same_few_questions_for_any_number(client, session, engine, admin_token):
    seen = []
    event.listen(engine, "before_cursor_execute", lambda *a: seen.append(a[2]))

    def asked():
        seen.clear()
        r = client.get("/api/admin/users?size=100", headers=bearer(admin_token))
        assert r.status_code == 200
        return len(seen)

    few = asked()
    session.add_all(User(email=f"p{i}@example.com", name="P", password_hash="x", role="user", status="active") for i in range(20))
    session.commit()
    assert asked() == few


def test_an_admin_opening_a_person_does_not_download_their_screens(client, session, admin_token):
    uid = _fill(session, 1)
    assert "row" not in client.get(f"/api/admin/users/{uid}/chats", headers=bearer(admin_token)).text


def test_sqlite_lets_people_read_while_someone_saves(tmp_path):
    from app.db import make_engine

    with make_engine(f"sqlite:///{tmp_path / 'x.db'}").connect() as c:
        assert c.exec_driver_sql("PRAGMA journal_mode").scalar() == "wal"
        assert c.exec_driver_sql("PRAGMA synchronous").scalar() == 1
        assert c.exec_driver_sql("PRAGMA busy_timeout").scalar() == 15000


def test_the_screen_being_changed_counts_against_the_room_for_documents():
    from app.models import LlmProviderRow
    from app.routers.studio import _content
    from app.schemas.studio import FileIn

    p = LlmProviderRow(kind="vllm", base_url="http://q/v1", model="q", settings_json={"context_window": 24000, "max_output_tokens": 5500})  # room for 30000
    files = [FileIn(name="srs.txt", mime="text/plain", text="x" * 28000)]
    assert "too long" not in _content("hi", files, p)
    long = _content("hi" + "h" * 12000, files, p)
    assert "too long" in long and len(long) < 31000
