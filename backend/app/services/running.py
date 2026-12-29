"""The slow work (model calls, Git copies) going on right now.

Each one keeps a thread of the server busy, so there is a limit; more would stop
the whole app for everybody. It also keeps two requests from one chat, or two
that both see "19 of 20 used", from passing side by side.

It is kept in memory: a restart ends the work and clears the list. So run one
server process (one uvicorn worker). It also knows how far each one is, for the
app to show, and lets a person stop their own."""

import threading
from collections.abc import Callable, Iterator
from concurrent.futures import Future, wait
from contextlib import contextmanager
from contextvars import ContextVar
from dataclasses import dataclass, field

from fastapi import HTTPException
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.models import Chat, Message, User
from app.services import limits

PER_PERSON = 3
TOTAL = 24  # of the server's 40 threads: the rest serve pages, sign-ins and lists
RESTARTED = "The server was restarted before this was finished. Send it again."


class Stopped(RuntimeError):
    """The person pressed Stop."""

    def __init__(self):
        super().__init__("You stopped this.")


@dataclass(eq=False)
class _Job:
    user_id: str
    chat_id: str | None
    counted: bool
    progress: dict = field(default_factory=dict)
    stopped: threading.Event = field(default_factory=threading.Event)


_jobs: list[_Job] = []
_mine: ContextVar[_Job | None] = ContextVar("job", default=None)  # the job this request is doing
_lock = threading.Lock()


@contextmanager
def job(session: Session, user: User, *, chat_id: str | None = None, counted: bool = False, limited: bool = True) -> Iterator[None]:
    """[chat_id]: one at a time in this chat. [counted]: uses up a generation when
    it works. [limited]: refused when the person has no generations left."""
    mine = _Job(user.id, chat_id, counted)
    with _lock:
        own = [j for j in _jobs if j.user_id == user.id]
        if chat_id and any(j.chat_id == chat_id for j in _jobs):
            raise HTTPException(409, "I'm still working on your last message in this chat. Wait a moment, then refresh the page.")
        if limited:
            limits.check(session, user, being_made=sum(j.counted for j in own))
        if len(own) >= PER_PERSON:
            raise HTTPException(429, f"You can have {PER_PERSON} requests at once. Wait until one is finished.")
        if len(_jobs) >= TOTAL:
            raise HTTPException(429, "The server is busy with other people's requests. Try again in a minute.")
        _jobs.append(mine)
    token = _mine.set(mine)
    try:
        yield
    finally:
        _mine.reset(token)
        with _lock:
            _jobs.remove(mine)


def of(chat_id: str) -> _Job | None:
    """The work going on in this chat."""
    with _lock:
        return next((j for j in _jobs if j.chat_id == chat_id), None)


def show(**progress) -> None:
    """How far this request is."""
    if mine := _mine.get():
        mine.progress = progress


def stoppable[T](work: Callable[[], T]) -> T:
    """Does [work], but lets go of it when the person presses Stop. The model may
    still finish its answer, so that keeps one of the person's places until then."""
    mine = _mine.get()
    if mine is None:
        return work()
    if mine.stopped.is_set():
        raise Stopped
    done: Future[T] = Future()
    left = _Job(mine.user_id, None, False)

    def go() -> None:
        try:
            done.set_result(work())
        except BaseException as e:  # noqa: BLE001 — raised again below
            done.set_exception(e)
        with _lock:
            if left in _jobs:
                _jobs.remove(left)

    threading.Thread(target=go, daemon=True).start()
    while not wait([done], 0.2).done:
        if mine.stopped.is_set():
            with _lock:
                if not done.done():
                    _jobs.append(left)
            raise Stopped
    return done.result()


def end_interrupted(session: Session) -> None:
    """At the start: a message without an answer was being answered when the
    server stopped. It gets an error, so it can be sent again."""
    newest = select(Message.chat_id, func.max(Message.created_at).label("at")).group_by(Message.chat_id).subquery()
    waiting = select(Message).join(newest, (Message.chat_id == newest.c.chat_id) & (Message.created_at == newest.c.at)).join(Chat, Chat.id == Message.chat_id)
    for m in session.scalars(waiting.where(Message.sender == "user", Chat.deleted_at.is_(None))).all():
        plan = session.scalar(select(Message).where(Message.chat_id == m.chat_id, Message.plan_json.is_not(None)).order_by(Message.created_at.desc()).limit(1))
        if plan is not None and plan.plan_json and plan.plan_json.get("status") == "approved":
            built = session.scalar(select(Message.id).where(Message.chat_id == m.chat_id, Message.created_at > plan.created_at, Message.revision_id.is_not(None)).limit(1))
            if built is None:
                plan.plan_json = {**plan.plan_json, "status": "waiting"}
        session.add(Message(chat_id=m.chat_id, sender="ai", text=RESTARTED, error="restarted"))
    session.commit()
