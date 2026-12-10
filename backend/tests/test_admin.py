from datetime import timedelta

from sqlalchemy import select

from app.db import utcnow
from app.models import AuditLog, Chat, EmailOutbox, Message, UsageEvent, User
from app.services.security import hash_password

from .conftest import ADMIN_EMAIL, USER_EMAIL, USER_PW, bearer, login


def _uid(session, email):
    session.expire_all()
    return session.scalar(select(User).where(User.email == email)).id


def _pending(session, email="vrushti@njgroup.in", name="Vrushti Bhatt"):
    u = User(email=email, name=name, password_hash=hash_password("Pending-pass1"), status="pending")
    session.add(u)
    session.commit()
    return u.id


def _make_admin(session, email="abhishek@njgroup.in", role="admin"):
    u = User(email=email, name="Abhishek", password_hash=hash_password("Admin-pass-12"), status="active", role=role)
    session.add(u)
    session.commit()
    return u


def test_user_gets_403_on_admin_routes(client, user_token):
    for path in ("/api/admin/overview", "/api/admin/users", "/api/admin/prompts", "/api/admin/audit"):
        assert client.get(path, headers=bearer(user_token)).status_code == 403


def test_users_list_filters(client, session, admin_token):
    _pending(session)
    r = client.get("/api/admin/users?status=pending", headers=bearer(admin_token))
    assert r.status_code == 200
    body = r.json()
    assert body["total"] == 1 and body["items"][0]["email"] == "vrushti@njgroup.in"
    assert body["items"][0]["month_limit"] == 100
    r = client.get("/api/admin/users?q=CAT", headers=bearer(admin_token)).json()
    assert [u["email"] for u in r["items"]] == [USER_EMAIL]


def test_approve_pending_user_sets_active_and_queues_email_and_audit(client, session, admin_token):
    uid = _pending(session)
    r = client.post(f"/api/admin/users/{uid}/approve", headers=bearer(admin_token))
    assert r.status_code == 200
    assert r.json()["status"] == "active"
    session.expire_all()
    mail = session.scalars(select(EmailOutbox)).one()
    assert mail.to_email == "vrushti@njgroup.in" and mail.template == "approved"
    assert session.scalar(select(AuditLog).where(AuditLog.action == "user.approve", AuditLog.target_id == uid)) is not None


def test_reject_queues_email(client, session, admin_token):
    uid = _pending(session)
    assert client.post(f"/api/admin/users/{uid}/reject", headers=bearer(admin_token)).json()["status"] == "rejected"
    session.expire_all()
    assert session.scalars(select(EmailOutbox)).one().template == "rejected"


def test_disable_revokes_sessions_and_enable_restores(client, session, admin_token):
    refresh = login(client, USER_EMAIL, USER_PW).json()["refresh"]
    uid = _uid(session, USER_EMAIL)
    assert client.post(f"/api/admin/users/{uid}/disable", headers=bearer(admin_token)).json()["status"] == "disabled"
    assert client.post("/api/auth/refresh", json={"refresh": refresh}).status_code == 401
    assert client.post(f"/api/admin/users/{uid}/enable", headers=bearer(admin_token)).json()["status"] == "active"
    assert login(client, USER_EMAIL, USER_PW).status_code == 200


def test_cannot_remove_last_super_admin_422(client, session, admin_token):
    uid = _uid(session, ADMIN_EMAIL)
    r = client.post(f"/api/admin/users/{uid}/disable", headers=bearer(admin_token))
    assert r.status_code == 422
    assert r.json()["detail"] == "There must be at least one active super admin."
    r = client.patch(f"/api/admin/users/{uid}", json={"role": "user"}, headers=bearer(admin_token))
    assert r.status_code == 422


def test_only_super_admin_changes_roles_and_settings(client, session, admin_token):
    _make_admin(session)
    token = login(client, "abhishek@njgroup.in", "Admin-pass-12", as_admin=True).json()["access"]
    uid = _uid(session, USER_EMAIL)
    assert client.patch(f"/api/admin/users/{uid}", json={"role": "admin"}, headers=bearer(token)).status_code == 403
    assert client.put("/api/admin/settings", json={"signup_open": True}, headers=bearer(token)).status_code == 403
    assert client.post(f"/api/admin/users/{_uid(session, ADMIN_EMAIL)}/disable", headers=bearer(token)).status_code == 403
    r = client.patch(f"/api/admin/users/{uid}", json={"role": "admin"}, headers=bearer(admin_token))
    assert r.status_code == 200 and r.json()["role"] == "admin"
    r = client.put("/api/admin/settings", json={"signup_open": True, "allowed_domains": ["njgroup.in"], "retention_days": 90}, headers=bearer(admin_token))
    assert r.status_code == 200
    assert client.get("/api/admin/settings", headers=bearer(admin_token)).json()["allowed_domains"] == ["njgroup.in"]


def test_reset_password_returns_temp_and_forces_change(client, session, admin_token):
    uid = _uid(session, USER_EMAIL)
    temp = client.post(f"/api/admin/users/{uid}/reset-password", headers=bearer(admin_token)).json()["temp_password"]
    assert login(client, USER_EMAIL, USER_PW).status_code == 401
    r = login(client, USER_EMAIL, temp)
    assert r.status_code == 200 and r.json()["user"]["must_change_password"] is True


def test_set_limit_topup_reset_today(client, session, admin_token, user_token):
    uid = _uid(session, USER_EMAIL)
    r = client.put(f"/api/admin/users/{uid}/limits", json={"monthly_override": 10, "daily_override": 2}, headers=bearer(admin_token))
    assert r.status_code == 200
    for _ in range(2):
        session.add(UsageEvent(user_id=uid, kind="generate", success=True, created_at=utcnow() - timedelta(minutes=1)))
    session.commit()
    usage = client.get("/api/me/usage", headers=bearer(user_token)).json()
    assert (usage["day_used"], usage["day_limit"], usage["month_limit"]) == (2, 2, 10)
    assert client.post(f"/api/admin/users/{uid}/reset-today", headers=bearer(admin_token)).status_code == 204
    assert client.get("/api/me/usage", headers=bearer(user_token)).json()["day_used"] == 0
    r = client.post(f"/api/admin/users/{uid}/topups", json={"extra_generations": 5, "reason": "demo day"}, headers=bearer(admin_token))
    assert r.status_code == 200
    assert client.get("/api/me/usage", headers=bearer(user_token)).json()["month_limit"] == 15
    detail = client.get(f"/api/admin/users/{uid}", headers=bearer(admin_token)).json()
    assert detail["limits"]["monthly_override"] == 10 and detail["usage"]["month_limit"] == 15
    session.expire_all()
    actions = {a.action for a in session.scalars(select(AuditLog))}
    assert {"limits.set", "limits.reset_today", "limits.topup"} <= actions


def _chat_with_prompt(session, uid, prompt="Make a loan form", error=""):
    c = Chat(user_id=uid, title="Loan")
    session.add(c)
    session.flush()
    session.add(Message(chat_id=c.id, sender="user", text=prompt))
    session.add(Message(chat_id=c.id, sender="ai", text="Done", error=error))
    session.commit()
    return c.id


def test_viewing_user_chats_is_audited(client, session, admin_token):
    uid = _uid(session, USER_EMAIL)
    _chat_with_prompt(session, uid)
    r = client.get(f"/api/admin/users/{uid}/chats", headers=bearer(admin_token))
    assert r.status_code == 200 and r.json()["items"][0]["title"] == "Loan"
    session.expire_all()
    assert session.scalar(select(AuditLog).where(AuditLog.action == "user.view_history", AuditLog.target_id == uid)) is not None


def test_prompts_search_filters(client, session, admin_token):
    uid = _uid(session, USER_EMAIL)
    _chat_with_prompt(session, uid, "Make a loan form")
    _chat_with_prompt(session, uid, "Dashboard for SIP")
    r = client.get("/api/admin/prompts?q=loan", headers=bearer(admin_token)).json()
    assert r["total"] == 1
    row = r["items"][0]
    assert row["text"] == "Make a loan form" and row["user_email"] == USER_EMAIL and row["chat_title"] == "Loan"
    assert client.get(f"/api/admin/prompts?user={uid}", headers=bearer(admin_token)).json()["total"] == 2


def test_login_history_and_audit_list(client, session, admin_token):
    uid = _uid(session, USER_EMAIL)
    login(client, USER_EMAIL, "Wrong-pass-123!")
    logins = client.get(f"/api/admin/users/{uid}/logins", headers=bearer(admin_token)).json()["items"]
    assert logins[0]["success"] is False
    client.post(f"/api/admin/users/{uid}/disable", headers=bearer(admin_token))
    audit = client.get("/api/admin/audit?action=user.disable", headers=bearer(admin_token)).json()
    assert audit["total"] == 1 and audit["items"][0]["actor_email"] == ADMIN_EMAIL


def test_overview_counts(client, session, admin_token, user_token):
    uid = _uid(session, USER_EMAIL)
    _pending(session)
    session.add(UsageEvent(user_id=uid, kind="generate", success=True, model="qwen3", seconds=10, created_at=utcnow() - timedelta(minutes=5)))
    session.add(UsageEvent(user_id=uid, kind="generate", success=False, model="qwen3", seconds=2, error="timeout", created_at=utcnow() - timedelta(minutes=4)))
    session.commit()
    o = client.get("/api/admin/overview?days=30", headers=bearer(admin_token)).json()
    assert o["gens_today"] == 1 and o["gens_month"] == 1
    assert o["pending"] == 1
    assert o["success_rate"] == 0.5
    assert o["active_today"] >= 1
    assert len(o["daily"]) == 30 and o["daily"][-1]["count"] == 1
    assert o["top_users"][0]["email"] == USER_EMAIL
    assert o["top_models"][0]["model"] == "qwen3"
    assert o["recent_failures"][0]["error"] == "timeout"


def test_plans_get_and_update(client, admin_token):
    plans = client.get("/api/admin/plans", headers=bearer(admin_token)).json()
    pid = plans[0]["id"]
    r = client.put("/api/admin/plans", json=[{"id": pid, "name": "Default", "monthly_generations": 150, "daily_generations": 30, "max_upload_mb": 25, "is_default": True}], headers=bearer(admin_token))
    assert r.status_code == 200 and r.json()[0]["monthly_generations"] == 150


def test_admin_unknown_user_404(client, admin_token):
    assert client.get("/api/admin/users/nope", headers=bearer(admin_token)).status_code == 404


def test_overview_counts_event_just_after_ist_midnight(client, session, admin_token):
    from datetime import UTC, datetime

    from app.services.limits import TZ

    uid = _uid(session, USER_EMAIL)
    ist_midnight = datetime.combine(utcnow().astimezone(TZ).date(), datetime.min.time(), TZ)
    session.add(UsageEvent(user_id=uid, kind="generate", success=True, created_at=(ist_midnight + timedelta(minutes=1)).astimezone(UTC)))
    session.commit()
    o = client.get("/api/admin/overview?days=7", headers=bearer(admin_token)).json()
    assert o["gens_today"] == 1
    assert o["daily"][-1]["count"] == 1


def test_prompts_date_filter_uses_ist_days(client, session, admin_token):
    from datetime import UTC, datetime

    uid = _uid(session, USER_EMAIL)
    c = Chat(user_id=uid, title="Night")
    session.add(c)
    session.flush()
    # 00:10 IST on 5 Dec = 18:40 UTC on 4 Dec
    session.add(Message(chat_id=c.id, sender="user", text="late prompt", created_at=datetime(2026, 12, 4, 18, 40, tzinfo=UTC)))
    session.commit()
    r = client.get("/api/admin/prompts?from=2026-12-05&to=2026-12-05", headers=bearer(admin_token)).json()
    assert r["total"] == 1


def test_set_limits_keeps_fields_not_sent(client, session, admin_token):
    from app.models import UserLimit

    uid = _uid(session, USER_EMAIL)
    client.put(f"/api/admin/users/{uid}/limits", json={"allowed_provider_ids": ["p1"]}, headers=bearer(admin_token))
    client.put(f"/api/admin/users/{uid}/limits", json={"monthly_override": 50, "daily_override": None}, headers=bearer(admin_token))
    session.expire_all()
    lim = session.get(UserLimit, uid)
    assert lim.allowed_provider_ids == ["p1"]
    assert lim.monthly_override == 50
