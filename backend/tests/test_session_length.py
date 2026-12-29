"""A sign-in lasts one hour, however often the page is refreshed."""

from datetime import timedelta

import jwt
from sqlalchemy import select

from app.db import as_utc, utcnow
from app.models import RefreshToken
from tests.conftest import USER_EMAIL, USER_PW


def _login(client):
    return client.post("/api/auth/login", json={"email": USER_EMAIL, "password": USER_PW}).json()


def _refresh(client, body):
    return client.post("/api/auth/refresh", json={"refresh": body["refresh"]})


def _active(session):
    session.expire_all()
    return session.scalars(select(RefreshToken).where(RefreshToken.revoked_at.is_(None))).one()


def test_a_sign_in_lasts_one_hour(client):
    assert 3590 <= _login(client)["expires_in"] <= 3600


def test_refreshing_does_not_make_it_longer(client, session, settings):
    first = _login(client)
    row = _active(session)
    row.expires_at = utcnow() + timedelta(minutes=5)  # 55 minutes later
    session.commit()
    second = _refresh(client, first).json()
    assert 290 <= second["expires_in"] <= 300
    claims = jwt.decode(second["access"], settings.jwt_secret, algorithms=["HS256"])
    assert claims["exp"] <= utcnow().timestamp() + 300  # the access token ends with it


def test_after_the_hour_it_is_refused(client, session):
    first = _login(client)
    _active(session).expires_at = utcnow() - timedelta(seconds=1)
    session.commit()
    assert _refresh(client, first).status_code == 401


def test_a_seven_day_sign_in_from_an_older_version_is_cut_to_one_hour(client, session):
    first = _login(client)
    _active(session).expires_at = utcnow() + timedelta(days=7)
    session.commit()
    assert _refresh(client, first).json()["expires_in"] <= 3600
    assert as_utc(_active(session).expires_at) <= utcnow() + timedelta(hours=1)
