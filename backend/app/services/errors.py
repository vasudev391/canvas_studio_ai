"""Error monitoring: every failure in the app, the server or the model, grouped and counted.

What people typed is not wanted here: messages are scrubbed and cut short, and
request bodies are never stored.
"""

import hashlib
import logging
import re
import traceback

from fastapi import Request
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError, SQLAlchemyError

from app.db import as_utc, utcnow
from app.models import ErrorGroup

log = logging.getLogger("nj.errors")
MAX_USERS = 100
MAX_GROUPS = 2000  # a runaway or hostile client can't fill the database
MAX_STACK = 6000

_SCRUB = [
    (re.compile(r"data:[\w/+.\-]+;base64,[A-Za-z0-9+/=]+"), "<file>"),
    (re.compile(r"(?i)\bbearer\s+[\w.\-]+"), "Bearer <token>"),
    (re.compile(r"\beyJ[\w\-]+\.[\w\-]+\.[\w\-]+"), "<token>"),
    (re.compile(r"\bsk-[\w\-]{8,}"), "<key>"),
    (re.compile(r"(?i)((?:password|secret|token|api_?key)[\"']?\s*[:=]\s*)[\"']?[^\s\"',}]+[\"']?"), r"\1<hidden>"),
    (re.compile(r"(?<=://)[^/\s:@]+:[^/\s@]+(?=@)"), "<login>"),
    (re.compile(r"[\w.+\-]+@[\w\-]+\.[\w.\-]+"), "<email>"),
    (re.compile(r"\b(?:\d[ \-]?){9,}\d\b"), "<number>"),
]
# Parts that differ between two hits of the same bug.
_VARIES = re.compile(r"0x[0-9a-f]+|[0-9a-f]{8}-[0-9a-f\-]{27}|\d+", re.I)


def scrub(text: str, limit: int) -> str:
    text = (text or "").replace("\x00", "")[: limit * 4]
    for pattern, to in _SCRUB:
        text = pattern.sub(to, text)
    return text[:limit]


def fingerprint(source: str, kind: str, message: str, place: str) -> str:
    same = "|".join([source, kind, _VARIES.sub("#", message)[:300], _VARIES.sub("#", place)])
    return hashlib.sha256(same.encode()).hexdigest()


def record(sessionmaker, *, source: str, kind: str, message: str, stack: str = "", place: str = "", client: str = "",
           user_id: str | None = None, count: int = 1) -> str | None:
    """Saves one failure and returns its short reference. Never raises: monitoring
    must not turn a small problem into a bigger one."""
    kind, message, place = scrub(kind, 120), scrub(message, 1000), scrub(place, 200)
    fp = fingerprint(source, kind, message, place)
    for _ in range(2):  # second try: another request created the same group first
        try:
            with sessionmaker() as s:
                g = s.scalar(select(ErrorGroup).where(ErrorGroup.fingerprint == fp).with_for_update())
                if g is None:
                    if (s.scalar(select(func.count(ErrorGroup.id))) or 0) >= MAX_GROUPS:
                        log.warning("Error list is full (%s); not saved: %s %s", MAX_GROUPS, kind, message)
                        return None
                    g = ErrorGroup(fingerprint=fp, source=source, kind=kind, place=place, count=0, user_ids=[], status="open")
                    s.add(g)
                elif g.status == "fixed":
                    g.status, g.came_back = "open", True
                g.message, g.client, g.last_seen = message, scrub(client, 255), utcnow()
                if stack:
                    g.stack = scrub(stack, MAX_STACK)
                g.count += count
                if user_id and user_id not in g.user_ids and len(g.user_ids) < MAX_USERS:
                    g.user_ids = [*g.user_ids, user_id]
                s.commit()
                return fp[:8]
        except IntegrityError:
            continue
        except Exception:  # noqa: BLE001
            log.exception("Couldn't save an error report")
            return None
    return None


def record_exception(request: Request, exc: Exception) -> str | None:
    """An unexpected exception in a route."""
    # Database errors print the values being saved; keep only the driver's own first line.
    message = str(getattr(exc, "orig", None) or type(exc).__name__).splitlines()[0] if isinstance(exc, SQLAlchemyError) else str(exc)
    stack = "".join(traceback.format_list(traceback.extract_tb(exc.__traceback__)[-25:]))
    log.error("%s: %s\n%s", type(exc).__name__, scrub(message, 1000), stack)
    return _from_request(request, "server", type(exc).__name__, message, stack)


def _from_request(request: Request, source: str, kind: str, message: str, stack: str = "") -> str | None:
    route = request.scope.get("route")
    return record(
        request.app.state.sessionmaker, source=source, kind=kind, message=message, stack=stack,
        place=f"{request.method} {getattr(route, 'path', None) or request.url.path}",
        client=request.headers.get("user-agent", ""), user_id=getattr(request.state, "user_id", None),
    )


def record_failure(request: Request, status: int, detail: str) -> str | None:
    """A failure the server expected and explained (502 = the AI model)."""
    log.warning("HTTP %s %s: %s", status, request.url.path, scrub(detail, 1000))
    return _from_request(request, "model" if status == 502 else "server", f"HTTP {status}", detail)


def as_json(g: ErrorGroup) -> dict:
    return {
        "id": g.id, "ref": g.fingerprint[:8], "source": g.source, "kind": g.kind, "message": g.message, "stack": g.stack, "place": g.place,
        "client": g.client, "count": g.count, "users": len(g.user_ids or []), "status": g.status, "came_back": g.came_back,
        "first_seen": as_utc(g.first_seen).isoformat(), "last_seen": as_utc(g.last_seen).isoformat(),
    }


def report(groups: list[ErrorGroup]) -> str:
    """Plain text to paste into a bug ticket or give to a developer or AI assistant."""
    out = [f"# NJ Canvas AI: {len(groups)} open error{'' if len(groups) == 1 else 's'}", "Most people affected first."]
    for i, g in enumerate(groups, 1):
        out += [
            "", f"## {i}. {g.kind}: {g.message.splitlines()[0][:200] if g.message else ''}",
            f"- Ref {g.fingerprint[:8]} · {g.source} · {g.place}",
            f"- {g.count} time(s), {len(g.user_ids or [])} signed-in user(s), {as_utc(g.first_seen):%d %b %Y} to {as_utc(g.last_seen):%d %b %Y %H:%M} UTC"
            + (" · CAME BACK after being marked fixed" if g.came_back else ""),
        ]
        if "\n" in g.message:
            out += ["", "```", g.message, "```"]
        if g.stack:
            out += ["", "```", g.stack.rstrip()[:3000], "```"]
    return "\n".join(out) + "\n"
