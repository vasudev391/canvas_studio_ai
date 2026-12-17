/** Admin: list, approve, disable and edit users; set their limits. Every change is audited. */
import { and, count, desc, eq, isNull, or, sql, type SQL } from "drizzle-orm";
import { log } from "../audit";
import { hashPassword, tempPassword } from "../auth/passwords";
import { revokeAll } from "../auth/service";
import type { Ctx } from "../context";
import { emailOutbox, usagePlans, usageTopups, userLimits, users, type User } from "../db/schema";
import { HttpError } from "../errors";
import * as limits from "../limits";
import { iso } from "../users/json";
import { guard, keepsASuperAdmin, snapshot, target, userRow } from "./common";
import type { LimitsInput } from "./schemas";
import { updateRow } from "../db/rows";
import { containsText, upsert } from "../db/dialect";

export async function list(ctx: Ctx, f: { status?: string; role?: string; q?: string; page: number; size: number }) {
  const where: SQL[] = [isNull(users.deleted_at)];
  if (f.status) where.push(eq(users.status, f.status));
  if (f.role) where.push(eq(users.role, f.role));
  if (f.q?.trim()) {
    const pattern = f.q.trim();
    where.push(or(containsText(users.email, pattern), containsText(users.name, pattern))!);
  }
  const [{ n }] = await ctx.db.select({ n: count() }).from(users).where(and(...where));
  const rows = await ctx.db
    .select()
    .from(users)
    .where(and(...where))
    .orderBy(sql`${users.status} <> 'pending'`, desc(users.created_at))
    .offset((f.page - 1) * f.size)
    .limit(f.size);
  return { items: await Promise.all(rows.map((u) => userRow(ctx, u))), total: Number(n) };
}

export async function detail(ctx: Ctx, uid: string) {
  const u = await target(ctx, uid);
  const [lim] = await ctx.db.select().from(userLimits).where(eq(userLimits.user_id, uid));
  const month = limits.monthKey(ctx.now(), ctx.settings.TIMEZONE);
  const tops = await ctx.db.select().from(usageTopups).where(and(eq(usageTopups.user_id, uid), eq(usageTopups.month, month)));
  return {
    ...(await userRow(ctx, u)),
    usage: await limits.usageFor(ctx, u),
    limits: {
      plan_id: lim?.plan_id ?? null,
      monthly_override: lim?.monthly_override ?? null,
      daily_override: lim?.daily_override ?? null,
      allowed_provider_ids: lim?.allowed_provider_ids ?? null,
      topups: tops.map((t) => ({ extra_generations: t.extra_generations, reason: t.reason, created_at: iso(t.created_at) })),
    },
  };
}

const STATUS = {
  approve: { status: "active", action: "user.approve", email: "approved" },
  reject: { status: "rejected", action: "user.reject", email: "rejected" },
  enable: { status: "active", action: "user.enable", email: null },
  disable: { status: "disabled", action: "user.disable", email: null },
} as const;
export type StatusAction = keyof typeof STATUS;
export const isStatusAction = (a: string): a is StatusAction => a in STATUS;

export async function changeStatus(ctx: Ctx, actor: User, uid: string, what: StatusAction, ip = "") {
  const { status, action, email } = STATUS[what];
  const u = await target(ctx, uid);
  guard(actor, u);
  if (status !== "active") await keepsASuperAdmin(ctx, u);
  const set: Partial<User> = { status };
  if (status === "active" && !u.approved_at) Object.assign(set, { approved_by: actor.id, approved_at: ctx.now() });
  const after = await updateRow(ctx.db, users, uid, set);
  if (status === "disabled" || status === "rejected") await revokeAll(ctx, uid);
  if (email) await ctx.db.insert(emailOutbox).values({ to_email: u.email, template: email, payload_json: { name: u.name } });
  await log(ctx, actor.id, action, "user", uid, { before: snapshot(u), after: snapshot(after), ip });
  return userRow(ctx, after);
}

export async function edit(ctx: Ctx, actor: User, uid: string, body: { role?: string | null; name?: string | null; department?: string | null }, ip = "") {
  const u = await target(ctx, uid);
  guard(actor, u);
  const set: Partial<User> = {};
  if (body.role != null && body.role !== u.role) {
    if (actor.role !== "super_admin") throw new HttpError(403, "Only a super admin can change roles.");
    if (body.role !== "super_admin") await keepsASuperAdmin(ctx, u);
    set.role = body.role;
  }
  if (body.name != null) set.name = body.name.trim();
  if (body.department != null) set.department = body.department.trim();
  const after = Object.keys(set).length ? await updateRow(ctx.db, users, uid, set) : u;
  if (set.role) await revokeAll(ctx, uid); // a new role takes effect at the next sign-in
  await log(ctx, actor.id, "user.update", "user", uid, { before: snapshot(u), after: snapshot(after), ip });
  return userRow(ctx, after);
}

export async function resetPassword(ctx: Ctx, actor: User, uid: string, ip = "") {
  const u = await target(ctx, uid);
  guard(actor, u);
  const temp = tempPassword();
  await ctx.db
    .update(users)
    .set({ password_hash: await hashPassword(temp), must_change_password: true, failed_logins: 0, locked_until: null })
    .where(eq(users.id, uid));
  await revokeAll(ctx, uid);
  await log(ctx, actor.id, "user.reset_password", "user", uid, { ip });
  return { temp_password: temp };
}

/** Fields left out of [body] keep their value; a field sent as null clears it. */
export async function setLimits(ctx: Ctx, actor: User, uid: string, body: LimitsInput, ip = "") {
  const u = await target(ctx, uid);
  const [lim] = await ctx.db.select().from(userLimits).where(eq(userLimits.user_id, uid));
  const before = {
    plan_id: lim?.plan_id ?? null,
    monthly_override: lim?.monthly_override ?? null,
    daily_override: lim?.daily_override ?? null,
    allowed_provider_ids: lim?.allowed_provider_ids ?? null,
  };
  if (body.plan_id != null) {
    const [plan] = await ctx.db.select({ id: usagePlans.id }).from(usagePlans).where(eq(usagePlans.id, body.plan_id));
    if (!plan) throw new HttpError(422, "That plan doesn't exist.");
  }
  const sent = Object.fromEntries(Object.entries(body).filter(([, v]) => v !== undefined)) as LimitsInput;
  await upsert(ctx.db, userLimits, userLimits.user_id, { user_id: uid, ...sent, updated_by: actor.id }, { ...sent, updated_by: actor.id });
  await log(ctx, actor.id, "limits.set", "user", uid, { before, after: sent, ip });
  return limits.usageFor(ctx, u);
}

export async function topup(ctx: Ctx, actor: User, uid: string, body: { extra_generations: number; reason: string }, ip = "") {
  const u = await target(ctx, uid);
  await ctx.db.insert(usageTopups).values({
    user_id: uid,
    month: limits.monthKey(ctx.now(), ctx.settings.TIMEZONE),
    extra_generations: body.extra_generations,
    reason: body.reason,
    granted_by: actor.id,
  });
  await log(ctx, actor.id, "limits.topup", "user", uid, { after: body, ip });
  return limits.usageFor(ctx, u);
}

export async function resetToday(ctx: Ctx, actor: User, uid: string, ip = "") {
  const u = await target(ctx, uid);
  await log(ctx, actor.id, "limits.reset_today", "user", uid, { ip });
  await limits.resetToday(ctx, u);
}
