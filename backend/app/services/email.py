"""Sends queued emails (approval, rejection, new sign-up) through NJ's SMTP relay.

Without SMTP settings emails stay queued; admins still see pending users in the panel.
"""

import smtplib
from collections.abc import Callable
from email.message import EmailMessage

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.db import utcnow
from app.models import EmailOutbox

Sender = Callable[[str, str, str], None]


def render(template: str, payload: dict, settings: Settings) -> tuple[str, str]:
    name = payload.get("name") or "there"
    if template == "approved":
        return "Your NJ Canvas AI access is approved", f"Hi {name},\n\nYour access is approved. Sign in here: {settings.app_url}\n\nNJ Canvas AI"
    if template == "rejected":
        return "Your NJ Canvas AI access request", f"Hi {name},\n\nYour request for access was not approved. Contact the NJ Canvas AI admins if you think this is a mistake.\n\nNJ Canvas AI"
    if template == "signup_pending":
        return (
            "New NJ Canvas AI access request",
            f"{payload.get('name')} ({payload.get('email')}) asked for access.\nReason: {payload.get('reason') or '—'}\n\nReview it in the admin panel: {settings.app_url}",
        )
    return "NJ Canvas AI", str(payload)


def smtp_sender(settings: Settings) -> Sender:
    def send(to: str, subject: str, body: str) -> None:
        msg = EmailMessage()
        msg["From"], msg["To"], msg["Subject"] = settings.smtp_from or settings.smtp_user, to, subject
        msg.set_content(body)
        with smtplib.SMTP(settings.smtp_host, settings.smtp_port, timeout=20) as s:
            s.starttls()
            if settings.smtp_user:
                s.login(settings.smtp_user, settings.smtp_password)
            s.send_message(msg)

    return send


def send_pending(session: Session, settings: Settings, sender: Sender | None = None, max_attempts: int = 5) -> int:
    """Sends queued mail; returns how many were sent."""
    if not settings.smtp_host:
        return 0
    sender = sender or smtp_sender(settings)
    sent = 0
    for m in session.scalars(select(EmailOutbox).where(EmailOutbox.status == "queued")).all():
        subject, body = render(m.template, m.payload_json or {}, settings)
        m.attempts += 1
        try:
            sender(m.to_email, subject, body)
        except Exception:  # noqa: BLE001 — retried next run, then marked failed
            if m.attempts >= max_attempts:
                m.status = "failed"
        else:
            m.status, m.sent_at = "sent", utcnow()
            sent += 1
        session.commit()
    return sent
