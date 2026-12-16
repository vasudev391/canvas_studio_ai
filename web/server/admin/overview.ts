/** Admin overview: activity, generations per day, top users and models, recent failures. */
import { and, count, eq, gte, inArray, isNull } from "drizzle-orm";
import type { Ctx } from "../context";
import { usageEvents, users } from "../db/schema";
import { COUNTED_KINDS, starts } from "../limits";
import { iso } from "../users/json";
import { DAY, localDate } from "./common";

type Event = typeof usageEvents.$inferSelect;
const round = (x: number, places: number) => Math.round(x * 10 ** places) / 10 ** places;

export async function overview(ctx: Ctx, days: number) {
  const tz = ctx.settings.TIMEZONE;
  const now = ctx.now();
  const { day: dayStart, month: monthStart } = starts(now, tz);
  const rangeStart = new Date(dayStart.getTime() - (days - 1) * DAY);
  const counted = inArray(usageEvents.kind, COUNTED_KINDS);

  const events = await ctx.db.select().from(usageEvents).where(and(counted, gte(usageEvents.created_at, rangeStart)));
  const ok = events.filter((e) => e.success);
  const perDay = new Map<string, number>();
  for (const e of ok) perDay.set(localDate(e.created_at, tz), (perDay.get(localDate(e.created_at, tz)) ?? 0) + 1);

  const monthOk = await ctx.db
    .select({ user_id: usageEvents.user_id })
    .from(usageEvents)
    .where(and(counted, eq(usageEvents.success, true), gte(usageEvents.created_at, monthStart)));
  const byUser = new Map<string, number>();
  for (const e of monthOk) byUser.set(e.user_id, (byUser.get(e.user_id) ?? 0) + 1);

  const failures = events
    .filter((e) => !e.success)
    .sort((a, b) => b.created_at.getTime() - a.created_at.getTime())
    .slice(0, 10);
  const ids = [...new Set([...byUser.keys(), ...failures.map((e) => e.user_id)])];
  const people = new Map(ids.length ? (await ctx.db.select().from(users).where(inArray(users.id, ids))).map((u) => [u.id, u]) : []);

  const models = new Map<string, Event[]>();
  for (const e of events) models.set(e.model || "—", [...(models.get(e.model || "—") ?? []), e]);

  const n = async (where: ReturnType<typeof and>) => Number((await ctx.db.select({ n: count() }).from(users).where(where))[0].n);
  const today = localDate(now, tz);

  return {
    active_today: await n(gte(users.last_active_at, dayStart)),
    active_month: await n(gte(users.last_active_at, monthStart)),
    gens_today: perDay.get(today) ?? 0,
    gens_month: monthOk.length,
    success_rate: events.length ? round(ok.length / events.length, 3) : null,
    avg_seconds: ok.length ? round(ok.reduce((s, e) => s + e.seconds, 0) / ok.length, 1) : null,
    pending: await n(and(eq(users.status, "pending"), isNull(users.deleted_at))),
    users_total: await n(isNull(users.deleted_at)),
    daily: Array.from({ length: days }, (_, i) => {
      // Noon of each local day, so the date is right whatever the offset.
      const date = localDate(new Date(dayStart.getTime() - (days - 1 - i) * DAY + DAY / 2), tz);
      return { date, count: perDay.get(date) ?? 0 };
    }),
    top_users: [...byUser.entries()]
      .sort((a, b) => b[1] - a[1])
      .slice(0, 5)
      .filter(([id]) => people.has(id))
      .map(([id, count]) => ({ id, name: people.get(id)!.name, email: people.get(id)!.email, count })),
    top_models: [...models.entries()]
      .map(([model, es]) => {
        const good = es.filter((e) => e.success);
        return {
          model,
          count: good.length,
          failed: es.length - good.length,
          avg_seconds: round(good.reduce((s, e) => s + e.seconds, 0) / Math.max(1, good.length), 1),
        };
      })
      .sort((a, b) => b.count - a.count)
      .slice(0, 5),
    recent_failures: failures.map((e) => ({
      user_email: people.get(e.user_id)?.email ?? "",
      model: e.model,
      error: e.error,
      created_at: iso(e.created_at),
    })),
  };
}
