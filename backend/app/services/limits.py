"""Per-user generation limits (spec §7). Counts come from usage_events."""

from dataclasses import dataclass
from datetime import UTC, datetime
from zoneinfo import ZoneInfo

from fastapi import HTTPException
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.db import as_utc, utcnow
from app.models import UsageEvent, UsagePlan, UsageTopup, User, UserLimit

COUNTED_KINDS = ("generate", "srs")
TZ = ZoneInfo("Asia/Kolkata")


@dataclass
class UsageSummary:
    month_used: int
    month_limit: int
    day_used: int
    day_limit: int


def _local(now: datetime) -> datetime:
    return now.astimezone(TZ)


def month_key(now: datetime) -> str:
    return _local(now).strftime("%Y-%m")


def _starts(now: datetime) -> tuple[datetime, datetime]:
    local = _local(now)
    day = local.replace(hour=0, minute=0, second=0, microsecond=0)
    month = day.replace(day=1)
    return month.astimezone(UTC), day.astimezone(UTC)


def default_plan(session: Session) -> UsagePlan:
    plan = session.scalar(select(UsagePlan).where(UsagePlan.is_default.is_(True)))
    return plan or UsagePlan(name="Default", monthly_generations=100, daily_generations=20, max_upload_mb=25, is_default=True)


def _counts(session: Session, user_ids: list[str], since: datetime) -> dict[str, int]:
    rows = session.execute(
        select(UsageEvent.user_id, func.count(UsageEvent.id))
        .where(UsageEvent.user_id.in_(user_ids), UsageEvent.success.is_(True), UsageEvent.kind.in_(COUNTED_KINDS), UsageEvent.created_at >= since)
        .group_by(UsageEvent.user_id)
    )
    return {uid: n for uid, n in rows}


def usage_for(session: Session, user: User, now: datetime | None = None) -> UsageSummary:
    return usage_for_all(session, [user], now)[user.id]


def usage_for_all(session: Session, users: list[User], now: datetime | None = None) -> dict[str, UsageSummary]:
    """The same few queries for any number of people (plus one for each whose day was reset)."""
    now = now or utcnow()
    ids = [u.id for u in users]
    own = {x.user_id: x for x in session.scalars(select(UserLimit).where(UserLimit.user_id.in_(ids)))}
    plans = {p.id: p for p in session.scalars(select(UsagePlan))}
    default = default_plan(session)
    topups = select(UsageTopup.user_id, func.sum(UsageTopup.extra_generations)).where(UsageTopup.user_id.in_(ids), UsageTopup.month == month_key(now)).group_by(UsageTopup.user_id)
    extra = {uid: n for uid, n in session.execute(topups)}
    month_start, day_start = _starts(now)
    month, day = _counts(session, ids, month_start), _counts(session, ids, day_start)
    out = {}
    for uid in ids:
        limit = own.get(uid)
        plan = (plans.get(limit.plan_id) if limit and limit.plan_id else None) or default
        reset = as_utc(limit.day_reset_at) if limit else None
        out[uid] = UsageSummary(
            month_used=month.get(uid, 0),
            month_limit=(limit.monthly_override if limit and limit.monthly_override is not None else plan.monthly_generations) + (extra.get(uid) or 0),
            day_used=_counts(session, [uid], reset).get(uid, 0) if reset and reset > day_start else day.get(uid, 0),
            day_limit=limit.daily_override if limit and limit.daily_override is not None else plan.daily_generations,
        )
    return out


def check(session: Session, user: User, now: datetime | None = None, being_made: int = 0) -> UsageSummary:
    """[being_made]: generations of this person that are running and not counted yet."""
    s = usage_for(session, user, now)
    if being_made and (s.month_used + being_made >= s.month_limit > s.month_used or s.day_used + being_made >= s.day_limit > s.day_used):
        raise HTTPException(429, "Your last generation is being made right now. Wait until it is finished.")
    if s.month_used >= s.month_limit:
        raise HTTPException(429, f"You've used {s.month_used} of {s.month_limit} generations this month. Ask an admin for more.")
    if s.day_used >= s.day_limit:
        raise HTTPException(429, f"You've used {s.day_used} of {s.day_limit} generations today. Ask an admin for more.")
    return s


def record(
    session: Session,
    user: User,
    *,
    kind: str,
    provider_id: str | None,
    model: str,
    success: bool,
    error: str = "",
    prompt_tokens: int = 0,
    completion_tokens: int = 0,
    seconds: float = 0.0,
    chat_id: str | None = None,
) -> None:
    session.add(
        UsageEvent(
            user_id=user.id,
            chat_id=chat_id,
            provider_id=provider_id,
            model=model[:120],
            kind=kind,
            success=success,
            error=error[:2000],
            prompt_tokens=prompt_tokens,
            completion_tokens=completion_tokens,
            seconds=seconds,
        )
    )
    session.commit()


def reset_today(session: Session, user: User, now: datetime | None = None) -> None:
    limit = session.get(UserLimit, user.id)
    if limit is None:
        limit = UserLimit(user_id=user.id)
        session.add(limit)
    limit.day_reset_at = now or utcnow()
    session.commit()
