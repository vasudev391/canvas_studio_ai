"""Generated HTML is stored as files and only reachable through guarded endpoints."""

import io
import zipfile
from pathlib import Path

from sqlalchemy import select

from app.models import AuditLog, Revision

from .conftest import USER_EMAIL, USER_PW, bearer, login
from .test_collab import THIRD, THIRD_PW, _third, _token
from .test_studio import FakeLlm, _chat, _provider


def _generate(client, admin_token, user_token, times=1):
    client.app.state.llm = FakeLlm()
    pid = _provider(client, admin_token)
    chat = _chat(client, user_token)
    revs = []
    for _ in range(times):
        r = client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "A login screen", "provider_id": pid}, headers=bearer(user_token))
        assert r.status_code == 200, r.text
        revs.append(r.json()["revision"])
    return chat, revs


def test_html_is_written_to_a_file_under_the_owner_not_the_db(client, session, settings, admin_token, user_token):
    chat, [rev] = _generate(client, admin_token, user_token)
    row = session.scalar(select(Revision).where(Revision.id == rev["revision_id"]))
    assert row.html == ""
    path = Path(row.file_path)
    assert path.is_file() and path.parent == Path(settings.storage_dir) / "html" / chat["user_id"] / chat["id"]
    assert "<h1>Login</h1>" in path.read_text()
    assert row.size_bytes == path.stat().st_size and len(row.sha256) == 64
    assert rev["view_url"] == f"/api/revisions/{row.id}/html"
    assert "<h1>Login</h1>" in rev["html"]  # the Flutter app still gets it inline


def test_owner_views_file_with_sandbox_headers(client, admin_token, user_token):
    _, [rev] = _generate(client, admin_token, user_token)
    r = client.get(rev["view_url"], headers=bearer(user_token))
    assert r.status_code == 200
    assert r.headers["content-type"].startswith("text/html")
    assert r.headers["content-security-policy"].startswith("sandbox")
    assert r.headers["x-content-type-options"] == "nosniff"
    assert "no-store" in r.headers["cache-control"]
    assert "<h1>Login</h1>" in r.text


def test_download_is_an_attachment_named_after_the_chat(client, admin_token, user_token):
    _, [rev] = _generate(client, admin_token, user_token)
    r = client.get(rev["download_url"], headers=bearer(user_token))
    assert r.status_code == 200
    assert r.headers["content-disposition"] == 'attachment; filename="login-A.html"'


def test_chat_zip_holds_every_revision(client, admin_token, user_token):
    chat, _ = _generate(client, admin_token, user_token, times=2)
    r = client.get(f"/api/chats/{chat['id']}/download", headers=bearer(user_token))
    assert r.status_code == 200 and r.headers["content-type"] == "application/zip"
    names = zipfile.ZipFile(io.BytesIO(r.content)).namelist()
    assert names == ["login-A.html", "login-B.html"]


def test_strangers_get_404_and_signed_out_get_401(client, session, admin_token, user_token):
    chat, [rev] = _generate(client, admin_token, user_token)
    _third(session)
    other = _token(client, THIRD, THIRD_PW)
    client.cookies.clear()
    assert client.get(rev["view_url"], headers=bearer(other)).status_code == 404
    assert client.get(rev["download_url"], headers=bearer(other)).status_code == 404
    assert client.get(f"/api/chats/{chat['id']}/download", headers=bearer(other)).status_code == 404
    assert client.get("/api/revisions/nope/html", headers=bearer(other)).status_code == 404
    assert client.get(rev["view_url"]).status_code == 401


def test_shared_user_can_read_until_the_share_is_revoked(client, session, admin_token, user_token):
    chat, [rev] = _generate(client, admin_token, user_token)
    _third(session)
    other = _token(client, THIRD, THIRD_PW)
    share = client.post(f"/api/chats/{chat['id']}/shares", json={"email": THIRD, "permission": "view"}, headers=bearer(user_token)).json()
    assert client.get(rev["download_url"], headers=bearer(other)).status_code == 200
    assert client.delete(f"/api/shares/{share['id']}", headers=bearer(user_token)).status_code == 204
    assert client.get(rev["download_url"], headers=bearer(other)).status_code == 404


def test_admin_can_read_any_file_and_it_is_audited(client, session, admin_token, user_token):
    _, [rev] = _generate(client, admin_token, user_token)
    assert client.get(rev["view_url"], headers=bearer(admin_token)).status_code == 200
    assert session.scalar(select(AuditLog).where(AuditLog.action == "file.admin_read")) is not None


def test_fork_gets_its_own_file_under_the_new_owner(client, session, admin_token, user_token):
    chat, [rev] = _generate(client, admin_token, user_token)
    _third(session)
    other = _token(client, THIRD, THIRD_PW)
    client.post(f"/api/chats/{chat['id']}/shares", json={"email": THIRD, "permission": "view"}, headers=bearer(user_token))
    fork = client.post(f"/api/chats/{chat['id']}/fork", json={}, headers=bearer(other))
    assert fork.status_code == 200, fork.text
    new_rev = fork.json()["revisions"][0]
    assert new_rev["revision_id"] != rev["revision_id"]
    row = session.get(Revision, new_rev["revision_id"])
    assert fork.json()["user_id"] in row.file_path and Path(row.file_path).is_file()
    assert "<h1>Login</h1>" in client.get(new_rev["view_url"], headers=bearer(other)).text


def test_legacy_rows_with_html_in_the_db_still_serve(client, session, admin_token, user_token):
    chat = _chat(client, user_token)
    session.add(Revision(id="legacy-1", chat_id=chat["id"], label="A", html="<p>old</p>", created_by=chat["user_id"]))
    session.commit()
    r = client.get("/api/revisions/legacy-1/download", headers=bearer(user_token))
    assert r.status_code == 200 and r.text == "<p>old</p>"


def test_cookie_session_for_the_web_app(client, settings, admin_token, user_token):
    _, [rev] = _generate(client, admin_token, user_token)
    client.cookies.clear()
    r = login(client, USER_EMAIL, USER_PW)
    assert "nj_access" not in r.cookies  # the Flutter app's login sets no cookie
    r = client.post("/api/auth/login", json={"email": USER_EMAIL, "password": USER_PW, "set_cookie": True})
    set_cookie = r.headers.get_list("set-cookie")
    access = next(c for c in set_cookie if c.startswith("nj_access="))
    assert "HttpOnly" in access and "Path=/api" in access and "SameSite=lax" in access and "Secure" in access
    # The test client speaks plain http, which never sends a Secure cookie: sign in again without it.
    client.cookies.clear()
    settings.cookie_secure = False
    client.post("/api/auth/login", json={"email": USER_EMAIL, "password": USER_PW, "set_cookie": True})
    # The preview frame loads the file with the cookie alone.
    assert client.get(rev["view_url"]).status_code == 200
    # State-changing calls with the cookie need the CSRF header.
    assert client.post("/api/chats", json={"title": "x", "project_id": None, "input": "prompt"}).status_code == 403
    ok = client.post("/api/chats", json={"title": "x", "project_id": None, "input": "prompt"}, headers={"X-NJ-CSRF": "1"})
    assert ok.status_code == 200
    # Refresh works from the cookie, and logout clears both cookies.
    assert client.post("/api/auth/refresh", headers={"X-NJ-CSRF": "1"}).status_code == 200
    assert client.post("/api/auth/logout", headers={"X-NJ-CSRF": "1"}).status_code == 204
    assert client.get(rev["view_url"]).status_code == 401
