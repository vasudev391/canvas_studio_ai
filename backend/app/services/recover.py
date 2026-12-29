"""After a stop in the middle of an answer: says so, and lets the person go on."""

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.models import Chat, Message

STOPPED = "The server stopped before this was finished, so nothing was built. "


def unfinished_answers(session: Session) -> None:
    """Runs on start, before anyone is served: a chat whose last message is the
    person's own was waiting for an answer that will never come."""
    last = select(Message.chat_id, func.max(Message.created_at).label("at")).group_by(Message.chat_id).subquery()
    asked = select(Message).join(last, (Message.chat_id == last.c.chat_id) & (Message.created_at == last.c.at)).join(Chat, Chat.id == Message.chat_id).where(Message.sender == "user", Chat.deleted_at.is_(None))
    for m in session.scalars(asked).all():
        plan = next((x for x in session.scalars(select(Message).where(Message.chat_id == m.chat_id).order_by(Message.created_at.desc(), Message.id.desc())) if x.plan_json or x.revision_id), None)
        again = plan is not None and bool(plan.plan_json) and plan.plan_json.get("status") == "approved" and m.text.startswith("Approved the plan")
        if again:
            plan.plan_json = {**plan.plan_json, "status": "waiting"}
        session.add(Message(chat_id=m.chat_id, sender="ai", text=STOPPED + ("Approve the plan again." if again else "Please send your message again."), error="stopped"))
