from sqlalchemy import select

from app.models import LoginEvent, User

from .conftest import ADMIN_EMAIL, ADMIN_PW, USER_EMAIL, USER_PW, bearer, login


def test_login_ok_returns_tokens(client):
    r = login(client, USER_EMAIL, USER_PW)
    assert r.status_code == 200
    body = r.json()
    assert body["access"] and body["refresh"]
    assert body["user"]["email"] == USER_EMAIL
    assert body["user"]["role"] == "user"
    assert body["user"]["must_change_password"] is True


def test_wrong_password_401_and_lockout_after_5(client, session):
    for _ in range(5):
        r = login(client, USER_EMAIL, "Wrong-pass-123!")
        assert r.status_code == 401
        assert r.json()["detail"] == "Wrong email or password."
    r = login(client, USER_EMAIL, USER_PW)
    assert r.status_code == 403
    assert r.json()["detail"] == "Account locked. Try again in 15 minutes."
    assert session.scalar(select(LoginEvent).where(LoginEvent.success.is_(False))) is not None


def test_admin_tab_with_user_account_403(client):
    r = login(client, USER_EMAIL, USER_PW, as_admin=True)
    assert r.status_code == 403
    assert r.json()["detail"] == "This account isn't an admin."


def test_admin_login_on_admin_tab_ok(client):
    r = login(client, ADMIN_EMAIL, ADMIN_PW, as_admin=True)
    assert r.status_code == 200
    assert r.json()["user"]["role"] == "super_admin"


def test_disabled_user_cannot_login_or_refresh(client, session):
    refresh = login(client, USER_EMAIL, USER_PW).json()["refresh"]
    u = session.scalar(select(User).where(User.email == USER_EMAIL))
    u.status = "disabled"
    session.commit()
    r = login(client, USER_EMAIL, USER_PW)
    assert r.status_code == 403
    assert r.json()["detail"] == "This account is disabled. Ask an admin."
    assert client.post("/api/auth/refresh", json={"refresh": refresh}).status_code == 401


def test_disabled_user_access_token_stops_working(client, session, user_token):
    assert client.get("/api/me", headers=bearer(user_token)).status_code == 200
    u = session.scalar(select(User).where(User.email == USER_EMAIL))
    u.status = "disabled"
    session.commit()
    assert client.get("/api/me", headers=bearer(user_token)).status_code == 403


def test_email_case_insensitive(client):
    assert login(client, "  CatDeo@Gmail.COM ", USER_PW).status_code == 200


def test_refresh_rotates_token(client):
    first = login(client, USER_EMAIL, USER_PW).json()["refresh"]
    r = client.post("/api/auth/refresh", json={"refresh": first})
    assert r.status_code == 200
    assert r.json()["refresh"] != first
    assert client.post("/api/auth/refresh", json={"refresh": first}).status_code == 401


def test_logout_revokes_refresh(client):
    refresh = login(client, USER_EMAIL, USER_PW).json()["refresh"]
    assert client.post("/api/auth/logout", json={"refresh": refresh}).status_code == 204
    assert client.post("/api/auth/refresh", json={"refresh": refresh}).status_code == 401


def test_change_password_rule_and_revokes_refresh(client, user_token):
    refresh = login(client, USER_EMAIL, USER_PW).json()["refresh"]
    r = client.post("/api/auth/change-password", json={"current": USER_PW, "new": "short"}, headers=bearer(user_token))
    assert r.status_code == 422
    assert "10 characters" in r.json()["detail"]
    r = client.post("/api/auth/change-password", json={"current": "nope", "new": "Brand-new-pass1"}, headers=bearer(user_token))
    assert r.status_code == 422  # not 401: the app would read 401 as "session expired"
    assert r.json()["detail"] == "Your current password is wrong."
    r = client.post("/api/auth/change-password", json={"current": USER_PW, "new": "Brand-new-pass1"}, headers=bearer(user_token))
    assert r.status_code == 200
    fresh = r.json()
    assert fresh["user"]["must_change_password"] is False
    assert client.post("/api/auth/refresh", json={"refresh": refresh}).status_code == 401  # old sessions end
    assert client.post("/api/auth/refresh", json={"refresh": fresh["refresh"]}).status_code == 200  # this one goes on
    me = login(client, USER_EMAIL, "Brand-new-pass1").json()["user"]
    assert me["must_change_password"] is False


def test_me_requires_token_401(client):
    r = client.get("/api/me")
    assert r.status_code == 401
    assert r.json()["detail"] == "Please sign in."
