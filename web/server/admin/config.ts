/** Admin: usage plans, the audit log and app settings. */
import { and, asc, count, desc, eq, gte, inArray, lt, type SQL } from "drizzle-orm";
import { log } from "../audit";
import * as appSettings from "../app-settings";
import type { Ctx } from "../context";
import { auditLogs, usagePlans, users, type User } from "../db/schema";
import { HttpError } from "../errors";
import { iso } from "../users/json";
import { DAY, parseDate } from "./common";

type Plan = typeof usagePlans.$inferSelect;
const planJson = (p: Plan) => ({
  id: p.id,
  name: p.name,
  monthly_generations: p.monthly_generations,
  daily_generations: p.daily_generations,
  max_upload_mb: p.max_upload_mb,
  is_default: p.is_default,
});

export async function plans(ctx: Ctx) {
  return (await ctx.db.select().from(usagePlans).orderBy(desc(usagePlans.is_default), asc(usagePlans.name))).map(planJson);
}

export async function savePlans(
  ctx: Ctx,
  actor: User,
  body: { id?: string | null; name: string; monthly_generations: number; daily_generations: number; max_upload_mb: number; is_default: boolean }[],
  ip = "",
) {
  if (body.filter((p) => p.is_default).length !== 1) throw new HttpError(422, "Exactly one plan must be the default.");
  await ctx.db.transaction(async (tx) => {
    for (const { id, ...values } of body) {
      const [existing] = id ? await tx.select({ id: usagePlans.id }).from(usagePlans).where(eq(usagePlans.id, id)) : [];
      if (existing) await tx.update(usagePlans).set(values).where(eq(usagePlans.id, existing.id));
      else await tx.insert(usagePlans).values(values);
    }
  });
  await log(ctx, actor.id, "plans.update", "plans", "", { after: { plans: body }, ip });
  return plans(ctx);
}

export async function auditList(ctx: Ctx, f: { actor?: string; action?: string; from?: string; to?: string; page: number; size: number }) {
  const where: SQL[] = [];
  if (f.actor) where.push(eq(auditLogs.actor_id, f.actor));
  if (f.action) where.push(eq(auditLogs.action, f.action));
  const start = parseDate(f.from, ctx.settings.TIMEZONE);
  if (start) where.push(gte(auditLogs.created_at, start));
  const end = parseDate(f.to, ctx.settings.TIMEZONE);
  if (end) where.push(lt(auditLogs.created_at, new Date(end.getTime() + DAY)));
  const [{ n }] = await ctx.db.select({ n: count() }).from(auditLogs).where(and(...where));
  const rows = await ctx.db
    .select({ a: auditLogs, u: users })
    .from(auditLogs)
    .leftJoin(users, eq(users.id, auditLogs.actor_id))
    .where(and(...where))
    .orderBy(desc(auditLogs.created_at))
    .offset((f.page - 1) * f.size)
    .limit(f.size);
  const targetIds = [...new Set(rows.filter(({ a }) => a.target_type === "user").map(({ a }) => a.target_id))];
  const targets = new Map(
    targetIds.length ? (await ctx.db.select({ id: users.id, email: users.email }).from(users).where(inArray(users.id, targetIds))).map((u) => [u.id, u.email]) : [],
  );
  return {
    items: rows.map(({ a, u }) => ({
      id: a.id,
      action: a.action,
      actor_email: u?.email ?? "",
      actor_name: u?.name ?? "system",
      target_type: a.target_type,
      target_id: a.target_id,
      target_label: targets.get(a.target_id) ?? "",
      before: a.before_json,
      after: a.after_json,
      ip: a.ip,
      created_at: iso(a.created_at),
    })),
    total: Number(n),
  };
}

export const settings = (ctx: Ctx) => appSettings.getAll(ctx);

export async function putSettings(
  ctx: Ctx,
  actor: User,
  body: { signup_open?: boolean | null; allowed_domains?: string[] | null; retention_days?: number | null },
  ip = "",
) {
  const before = await appSettings.getAll(ctx);
  const changes: Record<string, unknown> = Object.fromEntries(Object.entries(body).filter(([, v]) => v != null));
  if (body.allowed_domains != null) {
    changes.allowed_domains = [...new Set(body.allowed_domains.map((d) => d.trim().toLowerCase().replace(/^@+/, "")).filter(Boolean))].sort();
  }
  for (const [k, v] of Object.entries(changes)) await appSettings.put(ctx, k, v, actor.id);
  await log(ctx, actor.id, "settings.update", "settings", "", { before, after: changes, ip });
  return appSettings.getAll(ctx);
}
