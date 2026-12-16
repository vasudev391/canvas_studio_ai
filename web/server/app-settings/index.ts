import { eq } from "drizzle-orm";
import type { Ctx } from "../context";
import { appSettings } from "../db/schema";
import { upsert } from "../db/dialect";

export const DEFAULTS: Record<string, unknown> = { signup_open: false, allowed_domains: [], retention_days: 180 };

export async function getAll(ctx: Ctx): Promise<Record<string, unknown>> {
  const out = { ...DEFAULTS };
  for (const row of await ctx.db.select().from(appSettings)) out[row.key] = row.value_json;
  return out;
}

export async function get<T = unknown>(ctx: Ctx, key: string): Promise<T> {
  const [row] = await ctx.db.select().from(appSettings).where(eq(appSettings.key, key));
  return (row ? row.value_json : DEFAULTS[key]) as T;
}

export async function put(ctx: Ctx, key: string, value: unknown, actorId: string | null): Promise<void> {
  await upsert(ctx.db, appSettings, appSettings.key, { key, value_json: value, updated_by: actorId }, { value_json: value, updated_by: actorId, updated_at: ctx.now() });
}
