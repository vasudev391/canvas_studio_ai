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


def _count(session: Session, user_id: str, since: datetime) -> int:
    return session.scalar(
        select(func.count(UsageEvent.id)).where(
            UsageEvent.user_id == user_id,
            UsageEvent.success.is_(True),
            UsageEvent.kind.in_(COUNTED_KINDS),
            UsageEvent.created_at >= since,
        )
    ) or 0


def topups(session: Session, user_id: str, now: datetime) -> int:
    return session.scalar(
        select(func.coalesce(func.sum(UsageTopup.extra_generations), 0)).where(
            UsageTopup.user_id == user_id, UsageTopup.month == month_key(now)
        )
    ) or 0


def usage_for(session: Session, user: User, now: datetime | None = None) -> UsageSummary:
    now = now or utcnow()
    limit = session.get(UserLimit, user.id)
    plan = session.get(UsagePlan, limit.plan_id) if limit and limit.plan_id else None
    plan = plan or default_plan(session)
    monthly = limit.monthly_override if limit and limit.monthly_override is not None else plan.monthly_generations
    daily = limit.daily_override if limit and limit.daily_override is not None else plan.daily_generations
    month_start, day_start = _starts(now)
    reset = as_utc(limit.day_reset_at) if limit else None
    if reset and reset > day_start:
        day_start = reset
    return UsageSummary(
        month_used=_count(session, user.id, month_start),
        month_limit=monthly + topups(session, user.id, now),
        day_used=_count(session, user.id, day_start),
        day_limit=daily,
    )


def check(session: Session, user: User, now: datetime | None = None) -> UsageSummary:
    s = usage_for(session, user, now)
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
