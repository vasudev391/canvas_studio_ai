"""Adding accounts (by an admin or by the person) and on-premises models for everyone."""

import pytest
from sqlalchemy import func, select

from app.models import AppSetting, AuditLog, LlmProviderRow, User
from app.services import llm_client

from .conftest import ADMIN_EMAIL, USER_EMAIL, bearer, login
from .test_signup import FORM
from .test_studio import dns  # noqa: F401

NEW = {"name": "Meera Iyer", "email": " Meera@NJGroup.in ", "department": "IT", "password": "First-pass-1"}
MODEL = {"name": "Qwen", "kind": "vllm", "model": "qwen", "base_url": "http://10.0.0.5:8000/v1"}


def _add(client, token, **changes):
    return client.post("/api/admin/users", json={**NEW, **changes}, headers=bearer(token))


# ------------------------------------------------------ an admin adds a user


def test_an_admin_adds_a_user_who_can_sign_in(client, admin_token):
    r = _add(client, admin_token)
    assert r.status_code == 201
    assert r.json()["user"]["email"] == "meera@njgroup.in" and r.json()["user"]["status"] == "active"
    assert r.json()["temp_password"] is None  # the admin typed it, so it isn't sent back
    user = login(client, "meera@njgroup.in", "First-pass-1").json()["user"]
    assert user["role"] == "user" and user["must_change_password"] is True


def test_without_a_password_the_server_makes_one(client, admin_token):
    temp = _add(client, admin_token, password="").json()["temp_password"]
    assert login(client, "meera@njgroup.in", temp).status_code == 200


@pytest.mark.parametrize("changes, status, detail", [
    ({"email": USER_EMAIL}, 409, "An account with this email already exists."),
    ({"email": "meera"}, 422, "Enter a valid email address."),
    ({"password": "short"}, 422, "Use at least 10 characters with a letter, a number and a symbol."),
    ({"name": "  "}, 422, "Enter a name."),
])
def test_an_account_that_cannot_be_added_says_why(client, admin_token, changes, status, detail):
    r = _add(client, admin_token, **changes)
    assert (r.status_code, r.json()["detail"]) == (status, detail)


def test_a_user_cannot_add_accounts(client, user_token):
    assert _add(client, user_token).status_code == 403


def test_only_a_super_admin_adds_an_admin(client, session, admin_token):
    assert _add(client, admin_token, role="admin").json()["user"]["role"] == "admin"
    plain = login(client, "meera@njgroup.in", "First-pass-1", as_admin=True).json()["access"]
    r = _add(client, plain, email="b@njgroup.in", role="admin")
    assert (r.status_code, r.json()["detail"]) == (403, "Only a super admin can add an admin.")
    assert _add(client, plain, email="b@njgroup.in").status_code == 201


def test_adding_a_user_is_in_the_audit_log_without_the_password(client, session, admin_token):
    _add(client, admin_token)
    session.expire_all()
    row = session.scalar(select(AuditLog).where(AuditLog.action == "user.create"))
    assert row.after_json["email"] == "meera@njgroup.in" and "First-pass-1" not in str(row.after_json)


# ------------------------------------------------- a person asks for an account


def test_people_can_create_an_account_unless_an_admin_closed_it(client, session):
    assert client.post("/api/auth/signup", json=FORM).status_code == 202
    session.add(AppSetting(key="signup_open", value_json=False))
    session.commit()
    assert client.post("/api/auth/signup", json={**FORM, "email": "b@njgroup.in"}).status_code == 403


def test_a_new_account_needs_a_name(client):
    r = client.post("/api/auth/signup", json={**FORM, "name": " "})
    assert (r.status_code, r.json()["detail"]) == (422, "Enter a name.")


def test_a_flood_of_requests_stops(client, session):
    session.add_all(User(email=f"p{i}@x.in", name="P", password_hash="x", status="pending") for i in range(100))
    session.commit()
    r = client.post("/api/auth/signup", json=FORM)
    assert (r.status_code, r.json()["detail"]) == (429, "Too many people are waiting for approval. Ask an admin.")
    assert session.scalar(select(func.count(User.id)).where(User.status == "pending")) == 100


# --------------------------------------------- on-premises models, for admins too


def test_an_admin_cannot_save_or_test_an_outside_model(client, admin_token, dns):  # noqa: F811
    client.app.state.llm_probe = lambda *a, **k: pytest.fail("the outside address was called")
    outside = {**MODEL, "base_url": "https://api.openai.com/v1"}
    h = bearer(admin_token)
    assert client.post("/api/llm/providers", json=outside, headers=h).status_code == 422
    assert client.post("/api/llm/test", json=outside, headers=h).status_code == 422
    pid = client.post("/api/llm/providers", json=MODEL, headers=h).json()["id"]
    assert client.patch(f"/api/llm/providers/{pid}", json=outside, headers=h).status_code == 422


def test_a_shared_outside_model_saved_earlier_is_not_called(dns, monkeypatch):  # noqa: F811
    monkeypatch.setattr(llm_client.httpx, "get", lambda *a, **k: pytest.fail("the outside address was called"))
    old = LlmProviderRow(name="Old", kind="vllm", base_url="https://api.openai.com/v1", model="m", settings_json={})
    r = llm_client.probe(old)
    assert r["ok"] is False and "self-hosted" in r["message"]


def test_the_sign_in_page_knows_if_people_can_create_an_account(client, session):
    assert client.get("/api/auth/options").json() == {"signup_open": True}
    session.add(AppSetting(key="signup_open", value_json=False))
    session.commit()
    assert client.get("/api/auth/options").json() == {"signup_open": False}
