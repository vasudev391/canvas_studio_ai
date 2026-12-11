from sqlalchemy.orm import Session

from app.models import AuditLog, User


def log(
    session: Session,
    actor: User | None,
    action: str,
    target_type: str = "",
    target_id: str = "",
    *,
    before: dict | None = None,
    after: dict | None = None,
    ip: str = "",
) -> None:
    """Adds an audit row; the caller commits with the change it records."""
    session.add(
        AuditLog(
            actor_id=actor.id if actor else None,
            action=action,
            target_type=target_type,
            target_id=target_id or "",
            before_json=before,
            after_json=after,
            ip=ip[:64],
        )
    )
