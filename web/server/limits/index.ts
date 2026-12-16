import { and, count, eq, gte, inArray, sum } from "drizzle-orm";
import type { Ctx } from "../context";
import { usageEvents, usagePlans, usageTopups, userLimits, type User } from "../db/schema";
import { HttpError } from "../errors";
import { upsert } from "../db/dialect";

/** Per-user generation limits. Counts come from usage_events; days and months follow the studio's time zone. */
export const COUNTED_KINDS = ["generate", "srs"];

export interface UsageSummary {
  month_used: number;
  month_limit: number;
  day_used: number;
  day_limit: number;
}

function parts(now: Date, tz: string) {
  const f = new Intl.DateTimeFormat("en-CA", { timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit" });
  const [y, m, d] = f.format(now).split("-").map(Number);
  return { y, m, d };
}

/** UTC instant of local midnight on y-m-d in [tz]. */
function localMidnight(y: number, m: number, d: number, tz: string): Date {
  const guess = Date.UTC(y, m - 1, d);
  const offset = (at: number) => {
    const p = new Intl.DateTimeFormat("en-US", {
      timeZone: tz, hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit",
    }).formatToParts(new Date(at));
    const g = (t: string) => Number(p.find((x) => x.type === t)!.value);
    return Date.UTC(g("year"), g("month") - 1, g("day"), g("hour"), g("minute"), g("second")) - at;
  };
  return new Date(guess - offset(guess - offset(guess)));
}

export function monthKey(now: Date, tz: string): string {
  const { y, m } = parts(now, tz);
  return `${y}-${String(m).padStart(2, "0")}`;
}

export function starts(now: Date, tz: string): { month: Date; day: Date } {
  const { y, m, d } = parts(now, tz);
  return { month: localMidnight(y, m, 1, tz), day: localMidnight(y, m, d, tz) };
}

async function defaultPlan(ctx: Ctx) {
  const [plan] = await ctx.db.select().from(usagePlans).where(eq(usagePlans.is_default, true));
  return plan ?? { monthly_generations: 100, daily_generations: 20, max_upload_mb: 25 };
}

async function countSince(ctx: Ctx, userId: string, since: Date): Promise<number> {
  const [row] = await ctx.db
    .select({ n: count() })
    .from(usageEvents)
    .where(and(eq(usageEvents.user_id, userId), eq(usageEvents.success, true), inArray(usageEvents.kind, COUNTED_KINDS), gte(usageEvents.created_at, since)));
  return Number(row?.n ?? 0);
}

export async function topups(ctx: Ctx, userId: string, now: Date): Promise<number> {
  const [row] = await ctx.db
    .select({ n: sum(usageTopups.extra_generations) })
    .from(usageTopups)
    .where(and(eq(usageTopups.user_id, userId), eq(usageTopups.month, monthKey(now, ctx.settings.TIMEZONE))));
  return Number(row?.n ?? 0);
}

export async function usageFor(ctx: Ctx, user: Pick<User, "id">, now = ctx.now()): Promise<UsageSummary> {
  const [limit] = await ctx.db.select().from(userLimits).where(eq(userLimits.user_id, user.id));
  const [assigned] = limit?.plan_id ? await ctx.db.select().from(usagePlans).where(eq(usagePlans.id, limit.plan_id)) : [];
  const plan = assigned ?? (await defaultPlan(ctx));
  const monthly = limit?.monthly_override ?? plan.monthly_generations;
  const daily = limit?.daily_override ?? plan.daily_generations;
  const s = starts(now, ctx.settings.TIMEZONE);
  const dayStart = limit?.day_reset_at && limit.day_reset_at > s.day ? limit.day_reset_at : s.day;
  return {
    month_used: await countSince(ctx, user.id, s.month),
    month_limit: monthly + (await topups(ctx, user.id, now)),
    day_used: await countSince(ctx, user.id, dayStart),
    day_limit: daily,
  };
}

export async function check(ctx: Ctx, user: Pick<User, "id">, now = ctx.now()): Promise<UsageSummary> {
  const s = await usageFor(ctx, user, now);
  if (s.month_used >= s.month_limit) {
    throw new HttpError(429, `You've used ${s.month_used} of ${s.month_limit} generations this month. Ask an admin for more.`);
  }
  if (s.day_used >= s.day_limit) {
    throw new HttpError(429, `You've used ${s.day_used} of ${s.day_limit} generations today. Ask an admin for more.`);
  }
  return s;
}

export async function record(
  ctx: Ctx,
  user: Pick<User, "id">,
  e: {
    kind: string;
    provider_id: string | null;
    model: string;
    success: boolean;
    error?: string;
    prompt_tokens?: number;
    completion_tokens?: number;
    seconds?: number;
    chat_id?: string | null;
  },
): Promise<void> {
  await ctx.db.insert(usageEvents).values({
    user_id: user.id,
    chat_id: e.chat_id ?? null,
    provider_id: e.provider_id,
    model: e.model.slice(0, 120),
    kind: e.kind,
    success: e.success,
    error: (e.error ?? "").slice(0, 2000),
    prompt_tokens: e.prompt_tokens ?? 0,
    completion_tokens: e.completion_tokens ?? 0,
    seconds: e.seconds ?? 0,
    created_at: ctx.now(),
  });
}

export async function resetToday(ctx: Ctx, user: Pick<User, "id">, now = ctx.now()): Promise<void> {
  await upsert(ctx.db, userLimits, userLimits.user_id, { user_id: user.id, day_reset_at: now }, { day_reset_at: now });
}

/** The largest file one upload may be, from the default usage plan. */
export async function maxUploadBytes(ctx: Ctx): Promise<number> {
  const [plan] = await ctx.db.select().from(usagePlans).where(eq(usagePlans.is_default, true));
  return (plan?.max_upload_mb ?? 25) * 1024 * 1024;
}
