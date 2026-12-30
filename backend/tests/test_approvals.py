"""Who approved which version of the screens, and when."""

import pytest
from sqlalchemy import select

from app.models import AuditLog, Chat, Revision, User

from .conftest import ADMIN_EMAIL, USER_EMAIL, bearer
from .test_collab import THIRD, THIRD_PW, _third, _token


@pytest.fixture()
def team(client, session, admin_token, user_token):
    """The user's chat with REV A and B; the admin may comment, a third one only view."""
    _third(session)
    me = session.scalar(select(User).where(User.email == USER_EMAIL))
    chat = Chat(user_id=me.id, title="Loan")
    session.add(chat)
    session.commit()
    for label in "AB":
        session.add(Revision(chat_id=chat.id, label=label, note="n", html=f"<p>{label}</p>", created_by=me.id))
        session.commit()
    for email, permission in ((ADMIN_EMAIL, "comment"), (THIRD, "view")):
        assert client.post(f"/api/chats/{chat.id}/shares", json={"email": email, "permission": permission}, headers=bearer(user_token)).status_code == 200
    third = _token(client, THIRD, THIRD_PW)

    def call(token, revision=None, approved=True):
        url, head = f"/api/chats/{chat.id}/approvals", bearer(token)
        return client.get(url, headers=head) if revision is None else client.post(url, json={"revision": revision, "approved": approved}, headers=head)

    call.owner, call.reviewer, call.viewer, call.chat = user_token, admin_token, third, chat.id
    return call


def _said(r):
    assert r.status_code == 200, r.text
    return [(a["revision"], a["name"], a["mine"]) for a in r.json()["approvals"]]


def test_a_reviewer_approves_a_version_and_everyone_with_the_chat_sees_who_and_when(team, session):
    reviewer = session.scalar(select(User).where(User.email == ADMIN_EMAIL)).name
    assert _said(team(team.owner)) == []
    assert _said(team(team.reviewer, "B")) == [("B", reviewer, True)]
    assert _said(team(team.owner)) == _said(team(team.viewer)) == [("B", reviewer, False)]
    assert team(team.owner).json()["approvals"][0]["at"]


def test_twice_is_once_and_it_can_be_taken_back(team, session):
    team(team.reviewer, "B")
    assert len(_said(team(team.reviewer, "B"))) == 1
    assert _said(team(team.reviewer, "B", approved=False)) == []
    assert _said(team(team.reviewer, "B", approved=False)) == []
    assert len(_said(team(team.reviewer, "B"))) == 1
    assert [a.action for a in session.scalars(select(AuditLog).where(AuditLog.action.like("chat.%approve%")).order_by(AuditLog.created_at))] == ["chat.approve", "chat.unapprove", "chat.approve"]


def test_several_people_can_approve_and_only_take_back_their_own(team):
    team(team.reviewer, "A")
    assert [r for r, _, _ in _said(team(team.owner, "A"))] == ["A", "A"]
    assert [m for _, _, m in _said(team(team.owner, "A", approved=False))] == [False]


def test_a_screen_that_changed_since_is_not_approved_any_more(team, session):
    team(team.reviewer, "B")
    session.scalar(select(Revision).where(Revision.label == "B")).html = "<p>more screens</p>"
    session.commit()
    assert _said(team(team.owner)) == []
    assert len(_said(team(team.reviewer, "B"))) == 1


def test_who_may_not(team, client):
    assert team(team.viewer, "B").status_code == 403
    assert team(team.owner, "Z").status_code == 404
    assert client.get("/api/chats/nope/approvals", headers=bearer(team.owner)).status_code == 404
    assert client.get(f"/api/chats/{team.chat}/approvals").status_code == 401
