from datetime import UTC, datetime, timedelta
from pathlib import Path

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from app.models import AttachmentRow, ErrorGroup, Message


def purge_old(session: Session, days: int, now: datetime, storage_dir: str = "") -> int:
    """Deletes prompts/answers and uploads older than [days]. Returns rows removed."""
    cutoff = (now - timedelta(days=days)).astimezone(UTC)
    old_files = session.scalars(select(AttachmentRow).where(AttachmentRow.created_at < cutoff)).all()
    for a in old_files:
        if a.storage_path:
            (Path(storage_dir) / a.storage_path).unlink(missing_ok=True)
    old_msg_ids = select(Message.id).where(Message.created_at < cutoff)
    n = len(old_files)
    session.execute(delete(AttachmentRow).where(AttachmentRow.created_at < cutoff), execution_options={"synchronize_session": False})
    session.execute(delete(AttachmentRow).where(AttachmentRow.message_id.in_(old_msg_ids)), execution_options={"synchronize_session": False})
    n += session.execute(delete(Message).where(Message.created_at < cutoff), execution_options={"synchronize_session": False}).rowcount or 0
    n += session.execute(delete(ErrorGroup).where(ErrorGroup.last_seen < cutoff), execution_options={"synchronize_session": False}).rowcount or 0
    session.commit()
    session.expire_all()
    return n
