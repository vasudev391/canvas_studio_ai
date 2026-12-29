"""Admin panel API (spec §10). Every route checks the role; every change is audited."""

from collections import Counter, defaultdict
from dataclasses import asdict
from datetime import UTC, date, datetime, timedelta

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response
from sqlalchemy import Select, func, or_, select
from sqlalchemy.orm import Session

from app.db import as_utc, utcnow
from app.deps import client_ip, get_session, require_admin, require_super_admin
from app.models import (
    AttachmentRow, AuditLog, Chat, EmailOutbox, LoginEvent, Message, Project, Revision, UsageEvent, UsagePlan, UsageTopup, User, UserLimit,
)
from app.schemas.admin import LimitsIn, PlanIn, SettingsIn, TopupIn, UserIn, UserPatch
from app.serializers import attachment_json, chats_json, iso, project_json
from app.services import app_settings, audit, limits
from app.services.auth import ADMIN_ROLES, new_account, revoke_all
from app.services.limits import COUNTED_KINDS, TZ
from app.services.security import hash_password, temp_password

router = APIRouter(prefix="/api/admin", tags=["admin"])

LAST_SUPER = "There must be at least one active super admin."


# ---------------------------------------------------------------- helpers


def _page(session: Session, stmt: Select, page: int, size: int) -> tuple[list, int]:
    total = session.scalar(select(func.count()).select_from(stmt.order_by(None).subquery())) or 0
    rows = session.execute(stmt.offset((page - 1) * size).limit(size)).all()
    return rows, total


def _target(session: Session, uid: str) -> User:
    u = session.get(User, uid)
    if u is None or u.deleted_at is not None:
        raise HTTPException(404, "That user wasn't found.")
    return u


def _guard(actor: User, target: User) -> None:
    if target.role in ADMIN_ROLES and actor.role != "super_admin":
        raise HTTPException(403, "Only a super admin can change another admin.")


def _keeps_a_super_admin(session: Session, target: User) -> None:
    """Call before removing super admin rights or active status from [target]."""
    if target.role != "super_admin" or target.status != "active":
        return
    others = session.scalar(
        select(func.count(User.id)).where(User.role == "super_admin", User.status == "active", User.id != target.id, User.deleted_at.is_(None))
    )
    if not others:
        raise HTTPException(422, LAST_SUPER)


def user_row(session: Session, u: User, usage: limits.UsageSummary | None = None) -> dict:
    s = usage or limits.usage_for(session, u)
    return {
        "id": u.id, "name": u.name, "email": u.email, "role": u.role, "status": u.status, "department": u.department,
        "reason": u.reason, "must_change_password": u.must_change_password, "last_active_at": iso(u.last_active_at),
        "last_login_at": iso(u.last_login_at), "created_at": iso(u.created_at), **asdict(s),
    }


def _snapshot(u: User) -> dict:
    return {"status": u.status, "role": u.role, "name": u.name, "department": u.department}


# --------------------------------------------------------------- overview


@router.get("/overview")
def overview(days: int = Query(30, ge=1, le=365), _: User = Depends(require_admin), session: Session = Depends(get_session)):
    now = utcnow()
    local_today = now.astimezone(TZ).date()
    local_midnight = datetime.combine(local_today, datetime.min.time(), TZ)
    # Compare in UTC: SQLite stores UTC text and can't compare other offsets.
    day_start = local_midnight.astimezone(UTC)
    month_start = local_midnight.replace(day=1).astimezone(UTC)
    range_start = (local_midnight - timedelta(days=days - 1)).astimezone(UTC)

    events = session.scalars(select(UsageEvent).where(UsageEvent.kind.in_(COUNTED_KINDS), UsageEvent.created_at >= range_start)).all()
    ok = [e for e in events if e.success]
    def local(e):  # noqa: E306
        return as_utc(e.created_at).astimezone(TZ)

    per_day = Counter(local(e).date() for e in ok)
    month_ok = session.scalars(select(UsageEvent).where(UsageEvent.kind.in_(COUNTED_KINDS), UsageEvent.success.is_(True), UsageEvent.created_at >= month_start)).all()
    by_user = Counter(e.user_id for e in month_ok)
    users = {u.id: u for u in session.scalars(select(User).where(User.id.in_(list(by_user))))} if by_user else {}
    models: dict[str, list] = defaultdict(list)
    for e in events:
        models[e.model or "—"].append(e)
    failures = sorted((e for e in events if not e.success), key=lambda e: e.created_at, reverse=True)[:10]
    fail_users = {u.id: u for u in session.scalars(select(User).where(User.id.in_({e.user_id for e in failures})))} if failures else {}

    return {
        "active_today": session.scalar(select(func.count(User.id)).where(User.last_active_at >= day_start)) or 0,
        "active_month": session.scalar(select(func.count(User.id)).where(User.last_active_at >= month_start)) or 0,
        "gens_today": per_day.get(local_today, 0),
        "gens_month": len(month_ok),
        "success_rate": round(len(ok) / len(events), 3) if events else None,
        "avg_seconds": round(sum(e.seconds for e in ok) / len(ok), 1) if ok else None,
        "pending": session.scalar(select(func.count(User.id)).where(User.status == "pending", User.deleted_at.is_(None))) or 0,
        "users_total": session.scalar(select(func.count(User.id)).where(User.deleted_at.is_(None))) or 0,
        "daily": [{"date": (local_today - timedelta(days=i)).isoformat(), "count": per_day.get(local_today - timedelta(days=i), 0)} for i in range(days - 1, -1, -1)],
        "top_users": [
            {"id": uid, "name": users[uid].name, "email": users[uid].email, "count": n} for uid, n in by_user.most_common(5) if uid in users
        ],
        "top_models": sorted(
            [
                {"model": m, "count": sum(1 for e in es if e.success), "failed": sum(1 for e in es if not e.success),
                 "avg_seconds": round(sum(e.seconds for e in es if e.success) / max(1, sum(1 for e in es if e.success)), 1)}
                for m, es in models.items()
            ],
            key=lambda r: -r["count"],
        )[:5],
        "recent_failures": [
            {"user_email": fail_users[e.user_id].email if e.user_id in fail_users else "", "model": e.model, "error": e.error, "created_at": iso(e.created_at)}
            for e in failures
        ],
    }


# ------------------------------------------------------------------ users


@router.get("/users")
def list_users(
    status: str | None = None, role: str | None = None, q: str | None = None,
    page: int = Query(1, ge=1), size: int = Query(50, ge=1, le=100),
    _: User = Depends(require_admin), session: Session = Depends(get_session),
):
    stmt = select(User).where(User.deleted_at.is_(None))
    if status:
        stmt = stmt.where(User.status == status)
    if role:
        stmt = stmt.where(User.role == role)
    if q:
        like = f"%{q.strip().lower()}%"
        stmt = stmt.where(or_(func.lower(User.email).like(like), func.lower(User.name).like(like)))
    rows, total = _page(session, stmt.order_by(User.status != "pending", User.created_at.desc(), User.id), page, size)
    usage = limits.usage_for_all(session, [r[0] for r in rows])
    return {"items": [user_row(session, r[0], usage[r[0].id]) for r in rows], "total": total}


@router.post("/users", status_code=201)
def add_user(body: UserIn, request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    """No approval needed. The password is a first one: the person is asked to change it."""
    if body.role in ADMIN_ROLES and actor.role != "super_admin":
        raise HTTPException(403, "Only a super admin can add an admin.")
    temp = None if body.password else temp_password()
    u = new_account(session, name=body.name, email=body.email, password=body.password or temp, role=body.role, status="active",
                    department=body.department.strip(), must_change_password=True, approved_by=actor.id, approved_at=utcnow())
    audit.log(session, actor, "user.create", "user", u.id, after={"email": u.email, **_snapshot(u)}, ip=client_ip(request))
    session.commit()
    return {"user": user_row(session, u), "temp_password": temp}


@router.get("/users/{uid}")
def user_detail(uid: str, _: User = Depends(require_admin), session: Session = Depends(get_session)):
    u = _target(session, uid)
    lim = session.get(UserLimit, uid)
    month = limits.month_key(utcnow())
    tops = session.scalars(select(UsageTopup).where(UsageTopup.user_id == uid, UsageTopup.month == month)).all()
    return {
        **user_row(session, u),
        "usage": asdict(limits.usage_for(session, u)),
        "limits": {
            "plan_id": lim.plan_id if lim else None,
            "monthly_override": lim.monthly_override if lim else None,
            "daily_override": lim.daily_override if lim else None,
            "topups": [{"extra_generations": t.extra_generations, "reason": t.reason, "created_at": iso(t.created_at)} for t in tops],
        },
    }


def _status_change(uid: str, new: str, action: str, request: Request, actor: User, session: Session, email_template: str | None = None):
    u = _target(session, uid)
    _guard(actor, u)
    if new != "active":
        _keeps_a_super_admin(session, u)
    before = _snapshot(u)
    u.status = new
    if new == "active" and u.approved_at is None:
        u.approved_by, u.approved_at = actor.id, utcnow()
    if new in ("disabled", "rejected"):
        revoke_all(session, u.id)
    if email_template:
        session.add(EmailOutbox(to_email=u.email, template=email_template, payload_json={"name": u.name}))
    audit.log(session, actor, action, "user", u.id, before=before, after=_snapshot(u), ip=client_ip(request))
    session.commit()
    return user_row(session, u)


@router.post("/users/{uid}/approve")
def approve(uid: str, request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    return _status_change(uid, "active", "user.approve", request, actor, session, "approved")


@router.post("/users/{uid}/reject")
def reject(uid: str, request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    return _status_change(uid, "rejected", "user.reject", request, actor, session, "rejected")


@router.post("/users/{uid}/enable")
def enable(uid: str, request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    return _status_change(uid, "active", "user.enable", request, actor, session)


@router.post("/users/{uid}/disable")
def disable(uid: str, request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    return _status_change(uid, "disabled", "user.disable", request, actor, session)


@router.patch("/users/{uid}")
def edit_user(uid: str, body: UserPatch, request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    u = _target(session, uid)
    _guard(actor, u)
    before = _snapshot(u)
    if body.role is not None and body.role != u.role:
        if actor.role != "super_admin":
            raise HTTPException(403, "Only a super admin can change roles.")
        if body.role != "super_admin":
            _keeps_a_super_admin(session, u)
        u.role = body.role
        revoke_all(session, u.id)  # new role takes effect on next sign-in
    if body.name is not None:
        u.name = body.name.strip()
    if body.department is not None:
        u.department = body.department.strip()
    audit.log(session, actor, "user.update", "user", u.id, before=before, after=_snapshot(u), ip=client_ip(request))
    session.commit()
    return user_row(session, u)


@router.post("/users/{uid}/reset-password")
def reset_password(uid: str, request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    u = _target(session, uid)
    _guard(actor, u)
    temp = temp_password()
    u.password_hash = hash_password(temp)
    u.must_change_password = True
    u.failed_logins, u.locked_until = 0, None
    revoke_all(session, u.id)
    audit.log(session, actor, "user.reset_password", "user", u.id, ip=client_ip(request))
    session.commit()
    return {"temp_password": temp}


# ----------------------------------------------------------------- limits


def _limit_row(session: Session, uid: str) -> UserLimit:
    lim = session.get(UserLimit, uid)
    if lim is None:
        lim = UserLimit(user_id=uid)
        session.add(lim)
    return lim


@router.put("/users/{uid}/limits")
def set_limits(uid: str, body: LimitsIn, request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    u = _target(session, uid)
    lim = _limit_row(session, uid)
    before = {"plan_id": lim.plan_id, "monthly_override": lim.monthly_override, "daily_override": lim.daily_override}
    if body.plan_id is not None and session.get(UsagePlan, body.plan_id) is None:
        raise HTTPException(422, "That plan doesn't exist.")
    sent = body.model_dump(exclude_unset=True)  # fields left out keep their value
    for field, value in sent.items():
        setattr(lim, field, value)
    lim.updated_by = actor.id
    audit.log(session, actor, "limits.set", "user", uid, before=before, after=sent, ip=client_ip(request))
    session.commit()
    return asdict(limits.usage_for(session, u))


@router.post("/users/{uid}/topups")
def topup(uid: str, body: TopupIn, request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    u = _target(session, uid)
    session.add(UsageTopup(user_id=uid, month=limits.month_key(utcnow()), extra_generations=body.extra_generations, reason=body.reason, granted_by=actor.id))
    audit.log(session, actor, "limits.topup", "user", uid, after=body.model_dump(), ip=client_ip(request))
    session.commit()
    return asdict(limits.usage_for(session, u))


@router.post("/users/{uid}/reset-today", status_code=204)
def reset_today(uid: str, request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    u = _target(session, uid)
    audit.log(session, actor, "limits.reset_today", "user", uid, ip=client_ip(request))
    limits.reset_today(session, u)  # commits
    return Response(status_code=204)


# ---------------------------------------------------------------- history


def _viewed(session: Session, actor: User, uid: str, tab: str, request: Request) -> None:
    audit.log(session, actor, "user.view_history", "user", uid, after={"tab": tab}, ip=client_ip(request))
    session.commit()


@router.get("/users/{uid}/chats")
def user_chats(uid: str, request: Request, page: int = Query(1, ge=1), size: int = Query(50, ge=1, le=100), actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    _target(session, uid)
    rows, total = _page(session, select(Chat).where(Chat.user_id == uid).order_by(Chat.updated_at.desc()), page, size)
    _viewed(session, actor, uid, "chats", request)
    return {"items": [{**j, "deleted": r[0].deleted_at is not None} for r, j in zip(rows, chats_json(session, [r[0] for r in rows], screens=False))], "total": total}


def _designs_stmt(uid: str | None = None) -> Select:
    latest = select(Revision.chat_id, func.max(Revision.created_at).label("at")).group_by(Revision.chat_id).subquery()
    stmt = (
        select(Revision, Chat, User)
        .join(latest, (Revision.chat_id == latest.c.chat_id) & (Revision.created_at == latest.c.at))
        .join(Chat, Chat.id == Revision.chat_id)
        .join(User, User.id == Chat.user_id)
        .order_by(Revision.created_at.desc())
    )
    return stmt.where(Chat.user_id == uid) if uid else stmt


def _design_json(rev: Revision, chat: Chat, user: User) -> dict:
    return {
        "chat_id": chat.id, "chat_title": chat.title, "user_id": user.id, "user_email": user.email, "user_name": user.name,
        "label": rev.label, "html": rev.html, "model": rev.model, "created_at": iso(rev.created_at),
    }


@router.get("/users/{uid}/designs")
def user_designs(uid: str, request: Request, page: int = Query(1, ge=1), size: int = Query(24, ge=1, le=100), actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    _target(session, uid)
    rows, total = _page(session, _designs_stmt(uid), page, size)
    _viewed(session, actor, uid, "designs", request)
    return {"items": [_design_json(*r) for r in rows], "total": total}


@router.get("/users/{uid}/projects")
def user_projects(uid: str, request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    _target(session, uid)
    rows = session.scalars(select(Project).where(Project.owner_id == uid).order_by(Project.created_at.desc())).all()
    _viewed(session, actor, uid, "projects", request)
    return {"items": [project_json(p) for p in rows], "total": len(rows)}


@router.get("/users/{uid}/uploads")
def user_uploads(uid: str, request: Request, page: int = Query(1, ge=1), size: int = Query(50, ge=1, le=100), actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    _target(session, uid)
    rows, total = _page(session, select(AttachmentRow).where(AttachmentRow.user_id == uid).order_by(AttachmentRow.created_at.desc()), page, size)
    _viewed(session, actor, uid, "uploads", request)
    return {"items": [{**attachment_json(r[0]), "created_at": iso(r[0].created_at)} for r in rows], "total": total}


@router.get("/users/{uid}/logins")
def user_logins(uid: str, page: int = Query(1, ge=1), size: int = Query(50, ge=1, le=100), _: User = Depends(require_admin), session: Session = Depends(get_session)):
    _target(session, uid)
    rows, total = _page(session, select(LoginEvent).where(LoginEvent.user_id == uid).order_by(LoginEvent.created_at.desc()), page, size)
    return {"items": [{"success": e.success, "reason": e.reason, "ip": e.ip, "user_agent": e.user_agent, "created_at": iso(e.created_at)} for (e,) in rows], "total": total}


# --------------------------------------------------------- across all users


def _parse_date(v: str | None) -> datetime | None:
    if not v:
        return None
    try:
        return datetime.combine(date.fromisoformat(v[:10]), datetime.min.time(), TZ).astimezone(UTC)
    except ValueError:
        raise HTTPException(422, f"Use a date like 2026-12-10, not '{v}'.")


@router.get("/prompts")
def prompts(
    request: Request, q: str | None = None, user: str | None = None, from_: str | None = Query(None, alias="from"), to: str | None = None,
    page: int = Query(1, ge=1), size: int = Query(50, ge=1, le=100), actor: User = Depends(require_admin), session: Session = Depends(get_session),
):
    stmt = select(Message, Chat, User).join(Chat, Chat.id == Message.chat_id).join(User, User.id == Chat.user_id).where(Message.sender == "user")
    if q:
        stmt = stmt.where(func.lower(Message.text).like(f"%{q.strip().lower()}%"))
    if user:
        stmt = stmt.where(Chat.user_id == user)
    if (start := _parse_date(from_)) is not None:
        stmt = stmt.where(Message.created_at >= start)
    if (end := _parse_date(to)) is not None:
        stmt = stmt.where(Message.created_at < end + timedelta(days=1))
    rows, total = _page(session, stmt.order_by(Message.created_at.desc()), page, size)
    audit.log(session, actor, "prompts.view", "prompts", "", after={"q": q, "user": user}, ip=client_ip(request))
    session.commit()
    return {
        "items": [
            {"id": m.id, "text": m.text, "created_at": iso(m.created_at), "chat_id": c.id, "chat_title": c.title, "user_id": u.id, "user_email": u.email, "user_name": u.name}
            for m, c, u in rows
        ],
        "total": total,
    }


@router.get("/projects")
def all_projects(page: int = Query(1, ge=1), size: int = Query(50, ge=1, le=100), _: User = Depends(require_admin), session: Session = Depends(get_session)):
    stmt = select(Project, User).join(User, User.id == Project.owner_id).where(Project.deleted_at.is_(None)).order_by(Project.created_at.desc())
    rows, total = _page(session, stmt, page, size)
    counts = dict(session.execute(select(Chat.project_id, func.count(Chat.id)).group_by(Chat.project_id)).all())
    return {"items": [{**project_json(p, counts.get(p.id, 0)), "owner_email": u.email, "owner_name": u.name} for p, u in rows], "total": total}


@router.get("/designs")
def all_designs(request: Request, page: int = Query(1, ge=1), size: int = Query(24, ge=1, le=100), actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    rows, total = _page(session, _designs_stmt(), page, size)
    audit.log(session, actor, "designs.view", "designs", "", ip=client_ip(request))
    session.commit()
    return {"items": [_design_json(*r) for r in rows], "total": total}


# ---------------------------------------------------------- plans, audit, settings


def _plan_json(p: UsagePlan) -> dict:
    return {"id": p.id, "name": p.name, "monthly_generations": p.monthly_generations, "daily_generations": p.daily_generations, "max_upload_mb": p.max_upload_mb, "is_default": p.is_default}


@router.get("/plans")
def plans(_: User = Depends(require_admin), session: Session = Depends(get_session)):
    return [_plan_json(p) for p in session.scalars(select(UsagePlan).order_by(UsagePlan.is_default.desc(), UsagePlan.name))]


@router.put("/plans")
def save_plans(body: list[PlanIn], request: Request, actor: User = Depends(require_admin), session: Session = Depends(get_session)):
    if sum(1 for p in body if p.is_default) != 1:
        raise HTTPException(422, "Exactly one plan must be the default.")
    for item in body:
        p = session.get(UsagePlan, item.id) if item.id else None
        if p is None:
            p = UsagePlan()
            session.add(p)
        p.name, p.monthly_generations, p.daily_generations, p.max_upload_mb, p.is_default = (
            item.name, item.monthly_generations, item.daily_generations, item.max_upload_mb, item.is_default,
        )
    audit.log(session, actor, "plans.update", "plans", "", after={"plans": [p.model_dump() for p in body]}, ip=client_ip(request))
    session.commit()
    return plans(actor, session)


@router.get("/audit")
def audit_log(
    actor: str | None = None, action: str | None = None, from_: str | None = Query(None, alias="from"), to: str | None = None,
    page: int = Query(1, ge=1), size: int = Query(50, ge=1, le=100), _: User = Depends(require_admin), session: Session = Depends(get_session),
):
    stmt = select(AuditLog, User).outerjoin(User, User.id == AuditLog.actor_id)
    if actor:
        stmt = stmt.where(AuditLog.actor_id == actor)
    if action:
        stmt = stmt.where(AuditLog.action == action)
    if (start := _parse_date(from_)) is not None:
        stmt = stmt.where(AuditLog.created_at >= start)
    if (end := _parse_date(to)) is not None:
        stmt = stmt.where(AuditLog.created_at < end + timedelta(days=1))
    rows, total = _page(session, stmt.order_by(AuditLog.created_at.desc()), page, size)
    targets = {u.id: u for u in session.scalars(select(User).where(User.id.in_({a.target_id for a, _ in rows if a.target_type == "user"})))} if rows else {}
    return {
        "items": [
            {
                "id": a.id, "action": a.action, "actor_email": u.email if u else "", "actor_name": u.name if u else "system",
                "target_type": a.target_type, "target_id": a.target_id,
                "target_label": targets[a.target_id].email if a.target_id in targets else "",
                "before": a.before_json, "after": a.after_json, "ip": a.ip, "created_at": iso(a.created_at),
            }
            for a, u in rows
        ],
        "total": total,
    }


@router.get("/settings")
def get_settings_(_: User = Depends(require_admin), session: Session = Depends(get_session)):
    return app_settings.get_all(session)


@router.put("/settings")
def put_settings(body: SettingsIn, request: Request, actor: User = Depends(require_super_admin), session: Session = Depends(get_session)):
    before = app_settings.get_all(session)
    changes = body.model_dump(exclude_none=True)
    if "allowed_domains" in changes:
        changes["allowed_domains"] = sorted({d.strip().lower().lstrip("@") for d in changes["allowed_domains"] if d.strip()})
    for k, v in changes.items():
        app_settings.put(session, k, v, actor.id)
    audit.log(session, actor, "settings.update", "settings", "", before=before, after=changes, ip=client_ip(request))
    session.commit()
    return app_settings.get_all(session)
