from sqlalchemy import select

from app.models import AuditLog, User
from app.services.security import hash_password

from .conftest import ADMIN_EMAIL, USER_EMAIL, bearer, login
from .test_studio import FakeLlm, _provider

PROFILE = {"colors": [{"name": "primary", "hex": "#0A5CFF"}], "font_family": "Figtree", "widgets": [{"name": "NjCard", "kind": "card", "uses": 9, "reuse": True}]}
THIRD = "neha@njgroup.in"
THIRD_PW = "Third-pass-123!"


def _third(session, status="active"):
    session.add(User(email=THIRD, name="Neha Joshi", password_hash=hash_password(THIRD_PW), status=status, role="user"))
    session.commit()


def _token(client, email, pw):
    return login(client, email, pw).json()["access"]


def _project(client, token):
    r = client.post("/api/projects", json={"name": "Partner app", "profile": PROFILE, "state_management": "Riverpod"}, headers=bearer(token))
    return r.json()["id"]


def _style(client, token, visibility="everyone", **extra):
    pid = _project(client, token)
    r = client.post("/api/styles", json={"name": "Partner blue", "description": "Cards and blue", "source_project_id": pid, "visibility": visibility, **extra}, headers=bearer(token))
    assert r.status_code == 200, r.text
    return r.json()


# ------------------------------------------------------------------ styles


def test_publish_style_from_project_copies_profile(client, user_token):
    s = _style(client, user_token)
    assert s["profile"]["colors"][0]["hex"] == "#0A5CFF"
    assert s["version"] == 1 and s["is_official"] is False and s["use_count"] == 0
    assert s["owner_name"] == "Cat Deo"


def test_cannot_publish_someone_elses_project(client, admin_token, user_token):
    pid = _project(client, admin_token)
    r = client.post("/api/styles", json={"name": "x", "source_project_id": pid, "visibility": "everyone"}, headers=bearer(user_token))
    assert r.status_code == 404


def test_private_style_hidden_from_others_everyone_style_visible(client, admin_token, user_token):
    _style(client, user_token, visibility="private")
    assert client.get("/api/styles", headers=bearer(admin_token)).json()["styles"] == []
    _style(client, user_token, visibility="everyone")
    assert len(client.get("/api/styles", headers=bearer(admin_token)).json()["styles"]) == 1


def test_only_owner_edits_and_profile_change_bumps_version(client, admin_token, user_token):
    s = _style(client, user_token)
    assert client.patch(f"/api/styles/{s['id']}", json={"name": "Hack"}, headers=bearer(admin_token)).status_code == 404
    r = client.patch(f"/api/styles/{s['id']}", json={"name": "Partner blue 2"}, headers=bearer(user_token)).json()
    assert r["version"] == 1
    r = client.patch(f"/api/styles/{s['id']}", json={"profile": {**PROFILE, "font_family": "Inter"}}, headers=bearer(user_token)).json()
    assert r["version"] == 2 and r["profile"]["font_family"] == "Inter"


def test_official_is_admin_only_and_listed_first(client, session, admin_token, user_token):
    first = _style(client, user_token)
    second = _style(client, user_token)
    assert client.put(f"/api/admin/styles/{second['id']}/official", json={"official": True}, headers=bearer(user_token)).status_code == 403
    r = client.put(f"/api/admin/styles/{second['id']}/official", json={"official": True}, headers=bearer(admin_token))
    assert r.status_code == 200 and r.json()["is_official"] is True
    ids = [s["id"] for s in client.get("/api/styles", headers=bearer(user_token)).json()["styles"]]
    assert ids == [second["id"], first["id"]]
    session.expire_all()
    assert session.scalar(select(AuditLog).where(AuditLog.action == "style.official")) is not None


def test_chat_with_style_uses_its_profile_and_counts_use(client, admin_token, user_token):
    fake = FakeLlm()
    client.app.state.llm = fake
    pid = _provider(client, admin_token)
    s = _style(client, user_token)
    chat = client.post("/api/chats", json={"title": "Login", "style_id": s["id"]}, headers=bearer(admin_token)).json()
    assert chat["style_id"] == s["id"]
    client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "login", "provider_id": pid, "files": []}, headers=bearer(admin_token))
    system = fake.calls[0][0]["content"]
    assert "#0A5CFF" in system and "NjCard" in system and "Partner blue" in system
    assert client.get("/api/styles", headers=bearer(user_token)).json()["styles"][0]["use_count"] == 1


def test_cannot_start_chat_with_private_style_of_someone_else(client, admin_token, user_token):
    s = _style(client, user_token, visibility="private")
    assert client.post("/api/chats", json={"title": "x", "style_id": s["id"]}, headers=bearer(admin_token)).status_code == 404


def test_deleted_style_disappears_and_chat_falls_back(client, admin_token, user_token):
    s = _style(client, user_token)
    chat = client.post("/api/chats", json={"title": "x", "style_id": s["id"]}, headers=bearer(admin_token)).json()
    assert client.delete(f"/api/styles/{s['id']}", headers=bearer(user_token)).status_code == 204
    assert client.get("/api/styles", headers=bearer(admin_token)).json()["styles"] == []
    assert client.get(f"/api/chats/{chat['id']}", headers=bearer(admin_token)).json()["style_removed"] is True


# ------------------------------------------------------------------ shares


def _chat_with_revision(client, admin_token, owner_token):
    client.app.state.llm = FakeLlm()
    pid = _provider(client, admin_token)
    chat = client.post("/api/chats", json={"title": "Loan form"}, headers=bearer(owner_token)).json()
    client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "loan form", "provider_id": pid, "files": []}, headers=bearer(owner_token))
    return chat["id"]


def test_share_view_and_read_but_not_comment(client, session, admin_token, user_token):
    _third(session)
    neha = _token(client, THIRD, THIRD_PW)
    cid = _chat_with_revision(client, admin_token, user_token)
    r = client.post(f"/api/chats/{cid}/shares", json={"email": " NEHA@njgroup.in ", "permission": "view"}, headers=bearer(user_token))
    assert r.status_code == 200, r.text
    shared = client.get("/api/shared-with-me", headers=bearer(neha)).json()["chats"]
    assert shared[0]["id"] == cid and shared[0]["permission"] == "view" and shared[0]["owner_name"] == "Cat Deo"
    full = client.get(f"/api/shared/{cid}", headers=bearer(neha)).json()
    assert full["revisions"][0]["id"] == "A"
    r = client.post(f"/api/chats/{cid}/comments", json={"body": "Bigger button", "revision": "A"}, headers=bearer(neha))
    assert r.status_code == 403
    assert client.post("/api/generate-ui", json={"chat_id": cid, "prompt": "x", "files": []}, headers=bearer(neha)).status_code == 404


def test_share_rules(client, session, admin_token, user_token):
    _third(session, status="pending")
    cid = _chat_with_revision(client, admin_token, user_token)
    me = client.post(f"/api/chats/{cid}/shares", json={"email": USER_EMAIL, "permission": "view"}, headers=bearer(user_token))
    assert me.status_code == 422 and me.json()["detail"] == "You already own this chat."
    nobody = client.post(f"/api/chats/{cid}/shares", json={"email": "ghost@njgroup.in", "permission": "view"}, headers=bearer(user_token))
    assert nobody.status_code == 404 and nobody.json()["detail"] == "No active account uses that email."
    pending = client.post(f"/api/chats/{cid}/shares", json={"email": THIRD, "permission": "view"}, headers=bearer(user_token))
    assert pending.status_code == 404
    not_owner = client.post(f"/api/chats/{cid}/shares", json={"email": ADMIN_EMAIL, "permission": "view"}, headers=bearer(admin_token))
    assert not_owner.status_code == 404


def test_reshare_updates_permission_and_unshare_removes_access(client, session, admin_token, user_token):
    _third(session)
    neha = _token(client, THIRD, THIRD_PW)
    cid = _chat_with_revision(client, admin_token, user_token)
    client.post(f"/api/chats/{cid}/shares", json={"email": THIRD, "permission": "view"}, headers=bearer(user_token))
    client.post(f"/api/chats/{cid}/shares", json={"email": THIRD, "permission": "comment"}, headers=bearer(user_token))
    shares = client.get(f"/api/chats/{cid}/shares", headers=bearer(user_token)).json()["shares"]
    assert len(shares) == 1 and shares[0]["permission"] == "comment"
    assert client.delete(f"/api/shares/{shares[0]['id']}", headers=bearer(user_token)).status_code == 204
    assert client.get(f"/api/shared/{cid}", headers=bearer(neha)).status_code == 404
    session.expire_all()
    assert {a.action for a in session.scalars(select(AuditLog))} >= {"chat.share", "chat.unshare"}


def test_fork_copies_revision_into_my_own_chat(client, session, admin_token, user_token):
    _third(session)
    neha = _token(client, THIRD, THIRD_PW)
    cid = _chat_with_revision(client, admin_token, user_token)
    assert client.post(f"/api/chats/{cid}/fork", json={}, headers=bearer(neha)).status_code == 404  # not shared yet
    client.post(f"/api/chats/{cid}/shares", json={"email": THIRD, "permission": "view"}, headers=bearer(user_token))
    r = client.post(f"/api/chats/{cid}/fork", json={"revision": "A"}, headers=bearer(neha))
    assert r.status_code == 200, r.text
    fork = r.json()
    assert fork["id"] != cid and fork["title"] == "Loan form (copy)"
    assert [rv["id"] for rv in fork["revisions"]] == ["A"] and "<h1>Login</h1>" in fork["revisions"][0]["html"]
    assert [c["id"] for c in client.get("/api/chats", headers=bearer(neha)).json()["chats"]] == [fork["id"]]


# ---------------------------------------------------------------- comments


def test_comment_permissions_and_resolve(client, session, admin_token, user_token):
    _third(session)
    neha = _token(client, THIRD, THIRD_PW)
    cid = _chat_with_revision(client, admin_token, user_token)
    client.post(f"/api/chats/{cid}/shares", json={"email": THIRD, "permission": "comment"}, headers=bearer(user_token))
    r = client.post(f"/api/chats/{cid}/comments", json={"body": "Make the CTA full width", "revision": "A", "x": 0.5, "y": 0.9}, headers=bearer(neha))
    assert r.status_code == 200, r.text
    c = r.json()
    assert c["author_name"] == "Neha Joshi" and c["resolved"] is False
    reply = client.post(f"/api/chats/{cid}/comments", json={"body": "Agreed", "parent_id": c["id"]}, headers=bearer(user_token)).json()
    assert reply["parent_id"] == c["id"]
    assert client.post(f"/api/chats/{cid}/comments", json={"body": "  "}, headers=bearer(user_token)).status_code == 422
    # Outsider can't read
    assert client.get(f"/api/chats/{cid}/comments", headers=bearer(admin_token)).status_code == 404
    # Owner resolves; author reopens
    assert client.post(f"/api/comments/{c['id']}/resolve", headers=bearer(user_token)).json()["resolved"] is True
    assert client.post(f"/api/comments/{c['id']}/reopen", headers=bearer(neha)).json()["resolved"] is False
    # Only the author deletes
    assert client.delete(f"/api/comments/{c['id']}", headers=bearer(user_token)).status_code == 403
    assert client.delete(f"/api/comments/{c['id']}", headers=bearer(neha)).status_code == 204
    listed = client.get(f"/api/chats/{cid}/comments", headers=bearer(user_token)).json()["comments"]
    assert [x["body"] for x in listed] == ["Agreed"]
