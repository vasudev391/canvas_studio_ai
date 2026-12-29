"""The slow work (model calls, Git copies) going on right now.

Each one keeps a thread of the server busy, so there is a limit; more would stop
the whole app for everybody. It also keeps two requests from one chat, or two
that both see "19 of 20 used", from passing side by side.

It is kept in memory: a restart ends the work and clears the list. So run one
server process (one uvicorn worker)."""

import threading
from collections.abc import Iterator
from contextlib import contextmanager
from dataclasses import dataclass

from fastapi import HTTPException
from sqlalchemy.orm import Session

from app.models import User
from app.services import limits

PER_PERSON = 3
TOTAL = 24  # of the server's 40 threads: the rest serve pages, sign-ins and lists


@dataclass(eq=False)
class _Job:
    user_id: str
    chat_id: str | None
    counted: bool


_jobs: list[_Job] = []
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
    try:
        yield
    finally:
        with _lock:
            _jobs.remove(mine)
