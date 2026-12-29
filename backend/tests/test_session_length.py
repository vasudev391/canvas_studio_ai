"""Nobody is signed out while they use the app: every refresh of the sign-in
starts its time again. Only a sign-in nobody used for 30 days ends."""

from datetime import timedelta

import jwt
from sqlalchemy import select

from app.db import as_utc, utcnow
from app.models import RefreshToken
from tests.conftest import USER_EMAIL, USER_PW

MONTH = 30 * 24 * 3600


def _login(client):
    return client.post("/api/auth/login", json={"email": USER_EMAIL, "password": USER_PW}).json()


def _refresh(client, body):
    return client.post("/api/auth/refresh", json={"refresh": body["refresh"]})


def _active(session):
    session.expire_all()
    return session.scalars(select(RefreshToken).where(RefreshToken.revoked_at.is_(None))).one()


def test_there_is_no_one_hour_limit(client):
    assert _login(client)["expires_in"] > MONTH - 60


def test_using_the_app_keeps_you_signed_in(client, session, settings):
    first = _login(client)
    _active(session).expires_at = utcnow() + timedelta(minutes=5)  # almost over, also one from an older version
    session.commit()
    second = _refresh(client, first).json()
    assert second["expires_in"] > MONTH - 60
    assert as_utc(_active(session).expires_at) > utcnow() + timedelta(days=29)
    claims = jwt.decode(second["access"], settings.jwt_secret, algorithms=["HS256"])
    assert claims["exp"] <= utcnow().timestamp() + 60 * settings.access_minutes + 1  # a stolen one is useless soon


def test_a_sign_in_nobody_uses_ends(client, session):
    first = _login(client)
    _active(session).expires_at = utcnow() - timedelta(seconds=1)
    session.commit()
    assert _refresh(client, first).status_code == 401


def test_signing_out_still_ends_it(client):
    first = _login(client)
    client.post("/api/auth/logout", json={"refresh": first["refresh"]})
    assert _refresh(client, first).status_code == 401
