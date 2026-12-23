from datetime import UTC, datetime, timedelta

import pytest
from fastapi import HTTPException
from sqlalchemy import select

from app.models import UsageEvent, UsageTopup, User, UserLimit
from app.services import limits

from .conftest import USER_EMAIL, bearer

NOW = datetime(2026, 12, 10, 6, 0, tzinfo=UTC)  # 11:30 IST, 10 Dec


def _user(session):
    return session.scalar(select(User).where(User.email == USER_EMAIL))


def _events(session, user, n, at, success=True, kind="generate"):
    for _ in range(n):
        session.add(UsageEvent(user_id=user.id, kind=kind, success=success, created_at=at))
    session.commit()


def test_daily_cap_429_today_wording(session):
    u = _user(session)
    _events(session, u, 20, NOW - timedelta(hours=1))
    with pytest.raises(HTTPException) as e:
        limits.check(session, u, NOW)
    assert e.value.status_code == 429
    assert e.value.detail == "You've used 20 of 20 generations today. Ask an admin for more."


def test_monthly_cap_and_topup(session):
    u = _user(session)
    _events(session, u, 100, datetime(2026, 12, 2, 6, 0, tzinfo=UTC))
    with pytest.raises(HTTPException) as e:
        limits.check(session, u, NOW)
    assert e.value.detail == "You've used 100 of 100 generations this month. Ask an admin for more."
    session.add(UsageTopup(user_id=u.id, month="2026-12", extra_generations=5))
    session.commit()
    limits.check(session, u, NOW)  # allowed again
    assert limits.usage_for(session, u, NOW).month_limit == 105
    _events(session, u, 5, NOW - timedelta(hours=1))
    with pytest.raises(HTTPException):
        limits.check(session, u, NOW)


def test_failed_and_test_events_dont_count(session):
    u = _user(session)
    _events(session, u, 30, NOW - timedelta(hours=1), success=False)
    _events(session, u, 30, NOW - timedelta(hours=1), kind="test")
    s = limits.usage_for(session, u, NOW)
    assert (s.day_used, s.month_used) == (0, 0)


def test_ist_day_boundary(session):
    u = _user(session)
    _events(session, u, 1, datetime(2026, 12, 9, 18, 29, tzinfo=UTC))  # 23:59 IST, 9 Dec
    _events(session, u, 1, datetime(2026, 12, 9, 18, 31, tzinfo=UTC))  # 00:01 IST, 10 Dec
    s = limits.usage_for(session, u, NOW)
    assert s.day_used == 1
    assert s.month_used == 2


def test_ist_month_boundary(session):
    u = _user(session)
    _events(session, u, 1, datetime(2026, 11, 30, 18, 29, tzinfo=UTC))  # 23:59 IST, 30 Nov
    assert limits.usage_for(session, u, NOW).month_used == 0


def test_override_and_reset_today(session):
    u = _user(session)
    session.add(UserLimit(user_id=u.id, monthly_override=10, daily_override=3))
    session.commit()
    _events(session, u, 3, NOW - timedelta(hours=1))
    s = limits.usage_for(session, u, NOW)
    assert (s.month_limit, s.day_limit, s.day_used) == (10, 3, 3)
    with pytest.raises(HTTPException):
        limits.check(session, u, NOW)
    limits.reset_today(session, u, NOW)
    assert limits.usage_for(session, u, NOW).day_used == 0
    limits.check(session, u, NOW)


def test_record_and_me_usage_endpoint(client, session, user_token):
    u = _user(session)
    limits.record(session, u, kind="generate", provider_id=None, model="qwen", success=True)
    r = client.get("/api/me/usage", headers=bearer(user_token))
    assert r.status_code == 200
    body = r.json()
    assert body["month_used"] == 1 and body["month_limit"] == 100
    assert body["day_used"] == 1 and body["day_limit"] == 20
