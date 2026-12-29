from datetime import UTC, datetime, timedelta

from sqlalchemy import select

from app.db import utcnow
from app.models import AppSetting, AttachmentRow, Chat, EmailOutbox, Message, User
from app.services import email, retention

from .conftest import USER_EMAIL, bearer, login

FORM = {"name": "Vrushti Bhatt", "email": "Vrushti@NJGroup.in", "password": "Signup-pass-1", "department": "IT", "reason": "Hackathon team"}


def _open(session, domains=None):
    session.add(AppSetting(key="signup_open", value_json=True))
    session.add(AppSetting(key="allowed_domains", value_json=domains or []))
    session.commit()


def test_signup_creates_pending(client, session):
    _open(session)
    r = client.post("/api/auth/signup", json=FORM)
    assert r.status_code == 202
    assert r.json()["detail"] == "Thanks. An admin will review your request and email you."
    session.expire_all()
    u = session.scalar(select(User).where(User.email == "vrushti@njgroup.in"))
    assert u.status == "pending" and u.role == "user" and u.reason == "Hackathon team"
    assert login(client, "vrushti@njgroup.in", "Signup-pass-1").json()["detail"] == "Your account is waiting for admin approval."


def test_signup_closed_403(client, session):
    session.add(AppSetting(key="signup_open", value_json=False))
    session.commit()
    r = client.post("/api/auth/signup", json=FORM)
    assert r.status_code == 403
    assert r.json()["detail"] == "Sign-up is closed. Ask an admin for an account."


def test_signup_domain_not_allowed_422(client, session):
    _open(session, ["njindiainvest.com"])
    r = client.post("/api/auth/signup", json=FORM)
    assert r.status_code == 422
    assert r.json()["detail"] == "Use your work email (njindiainvest.com)."


def test_signup_bad_password_422(client, session):
    _open(session)
    r = client.post("/api/auth/signup", json={**FORM, "password": "short"})
    assert r.status_code == 422


def test_duplicate_email_409(client, session):
    _open(session)
    r = client.post("/api/auth/signup", json={**FORM, "email": USER_EMAIL})
    assert r.status_code == 409


def test_signup_notifies_admins(client, session):
    _open(session)
    client.post("/api/auth/signup", json=FORM)
    session.expire_all()
    mails = session.scalars(select(EmailOutbox).where(EmailOutbox.template == "signup_pending")).all()
    assert mails and all(m.payload_json["email"] == "vrushti@njgroup.in" for m in mails)


def test_send_pending_uses_sender_and_marks_sent(session, settings):
    session.add(EmailOutbox(to_email="a@njgroup.in", template="approved", payload_json={"name": "A"}))
    session.commit()
    sent = []
    settings.smtp_host = "smtp.njgroup.in"
    n = email.send_pending(session, settings, sender=lambda to, subject, body: sent.append((to, subject, body)))
    assert n == 1
    assert sent[0][0] == "a@njgroup.in" and "approved" in sent[0][1].lower()
    assert session.scalars(select(EmailOutbox)).one().status == "sent"


def test_send_pending_without_smtp_leaves_queued(session, settings):
    session.add(EmailOutbox(to_email="a@njgroup.in", template="approved", payload_json={}))
    session.commit()
    assert email.send_pending(session, settings) == 0
    assert session.scalars(select(EmailOutbox)).one().status == "queued"


def test_retention_purges_old_messages(session):
    uid = session.scalar(select(User).where(User.email == USER_EMAIL)).id
    c = Chat(user_id=uid, title="Old")
    session.add(c)
    session.flush()
    old = Message(chat_id=c.id, sender="user", text="old", created_at=utcnow() - timedelta(days=200))
    new = Message(chat_id=c.id, sender="user", text="new")
    session.add_all([old, new])
    session.flush()
    session.add(AttachmentRow(message_id=old.id, user_id=uid, file_name="old.pdf", created_at=utcnow() - timedelta(days=200)))
    session.commit()
    removed = retention.purge_old(session, days=180, now=datetime.now(UTC))
    assert removed == 2
    assert [m.text for m in session.scalars(select(Message))] == ["new"]
    assert session.scalars(select(AttachmentRow)).all() == []


def test_admin_sees_pending_signup(client, session, admin_token):
    _open(session)
    client.post("/api/auth/signup", json=FORM)
    items = client.get("/api/admin/users?status=pending", headers=bearer(admin_token)).json()["items"]
    assert items[0]["reason"] == "Hackathon team"
