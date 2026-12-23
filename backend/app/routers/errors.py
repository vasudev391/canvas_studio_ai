"""Error monitoring API: the app reports here; admins read and close the list."""

import time
from collections import defaultdict, deque

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Request, Response
from pydantic import BaseModel, Field
from sqlalchemy import case, select
from sqlalchemy.orm import Session

from app.deps import client_ip, get_session, get_settings, require_admin
from app.models import ErrorGroup, User
from app.config import Settings
from app.services import audit, errors, sourcemap
from app.services.auth import decode_access

router = APIRouter(tags=["errors"])

PER_MINUTE = 30


class ErrorIn(BaseModel):
    kind: str = Field(default="", max_length=300)
    message: str = Field(default="", max_length=8000)
    stack: str = Field(default="", max_length=30000)
    place: str = Field(default="", max_length=500)
    count: int = Field(default=1, ge=1, le=1000)


class StatusIn(BaseModel):
    status: str = Field(pattern="^(open|fixed)$")


def _too_many(request: Request) -> bool:
    seen: dict[str, deque] = request.app.state.__dict__.setdefault("_error_hits", defaultdict(deque))
    now, ip = time.monotonic(), client_ip(request)
    if len(seen) > 5000:
        seen.clear()
    hits = seen[ip]
    while hits and now - hits[0] > 60:
        hits.popleft()
    if len(hits) >= PER_MINUTE:
        return True
    hits.append(now)
    return False


@router.post("/api/errors", status_code=204)
def report_error(body: ErrorIn, request: Request, tasks: BackgroundTasks, settings: Settings = Depends(get_settings)):
    """No sign-in needed: the login page can break too. Always answers quickly."""
    if _too_many(request):
        return Response(status_code=429)
    uid, auth = None, request.headers.get("authorization", "")
    if auth.lower().startswith("bearer "):
        try:
            uid = decode_access(auth[7:], settings)
        except HTTPException:
            pass  # an expired session is no reason to lose the report
    maker, client = request.app.state.sessionmaker, request.headers.get("user-agent", "")

    def save():  # reading a big source map can take seconds; do it after answering
        try:
            stack = sourcemap.readable(body.stack, settings.web_dir)
        except Exception:  # noqa: BLE001 — a bad map still leaves the raw stack
            errors.log.exception("Couldn't read the source map")
            stack = body.stack
        errors.record(maker, source="app", kind=body.kind, message=body.message, stack=stack, place=body.place, client=client, user_id=uid, count=body.count)

    tasks.add_task(save)


@router.get("/api/admin/errors")
def list_errors(status: str | None = None, _: User = Depends(require_admin), session: Session = Depends(get_session)):
    stmt = select(ErrorGroup).order_by(case((ErrorGroup.status == "open", 0), else_=1), ErrorGroup.last_seen.desc()).limit(200)
    if status:
        stmt = stmt.where(ErrorGroup.status == status)
    return {"items": [errors.as_json(g) for g in session.scalars(stmt)]}


@router.get("/api/admin/errors/report")
def error_report(_: User = Depends(require_admin), session: Session = Depends(get_session)):
    rows = list(session.scalars(select(ErrorGroup).where(ErrorGroup.status == "open")))
    rows.sort(key=lambda g: (len(g.user_ids or []), g.count), reverse=True)
    return {"text": errors.report(rows[:50])}


@router.patch("/api/admin/errors/{eid}")
def set_status(eid: str, body: StatusIn, request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    g = session.get(ErrorGroup, eid)
    if g is None:
        raise HTTPException(404, "That error wasn't found.")
    g.status = body.status
    if body.status == "fixed":
        g.came_back = False
    audit.log(session, actor, f"error.{body.status}", "error", g.id, after={"ref": g.fingerprint[:8]}, ip=client_ip(request))
    session.commit()
    return errors.as_json(g)
