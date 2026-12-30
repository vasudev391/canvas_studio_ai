from sqlalchemy.orm import Session

from app.models import AppSetting

DEFAULTS: dict = {"signup_open": True, "allowed_domains": [], "retention_days": 180, "outside_models": False}


def get_all(session: Session) -> dict:
    out = dict(DEFAULTS)
    for row in session.query(AppSetting).filter(AppSetting.key.in_(DEFAULTS)):  # other rows are the server's own notes
        out[row.key] = row.value_json
    return out


def get(session: Session, key: str):
    row = session.get(AppSetting, key)
    return row.value_json if row else DEFAULTS.get(key)


def put(session: Session, key: str, value, actor_id: str | None) -> None:
    row = session.get(AppSetting, key)
    if row is None:
        session.add(AppSetting(key=key, value_json=value, updated_by=actor_id))
    else:
        row.value_json = value
        row.updated_by = actor_id
