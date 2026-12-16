import { eq } from "drizzle-orm";
import { hashPassword, normalizeEmail } from "../auth/passwords";
import type { Ctx } from "../context";
import { llmProviders, usagePlans, users } from "../db/schema";
import { encrypt, keySecret } from "../llm/secrets";

/**
 * Creates the default plan and the two default accounts if they don't exist.
 * Passwords come only from settings (.env). With no password set, that account is not
 * created: nothing secret ever lives in the repository.
 */
export async function seed(ctx: Ctx): Promise<void> {
  const [plan] = await ctx.db.select().from(usagePlans).where(eq(usagePlans.is_default, true));
  if (!plan) {
    await ctx.db.insert(usagePlans).values({ name: "Default", monthly_generations: 100, daily_generations: 20, max_upload_mb: 25, is_default: true });
  }
  const s = ctx.settings;
  const accounts = [
    [s.DEFAULT_ADMIN_EMAIL, s.DEFAULT_ADMIN_PASSWORD, "super_admin", "John Deo"],
    [s.DEFAULT_USER_EMAIL, s.DEFAULT_USER_PASSWORD, "user", "Cat Deo"],
  ] as const;
  for (const [rawEmail, password, role, name] of accounts) {
    if (!rawEmail || !password) continue;
    const email = normalizeEmail(rawEmail);
    const [exists] = await ctx.db.select({ id: users.id }).from(users).where(eq(users.email, email));
    if (exists) continue;
    await ctx.db.insert(users).values({
      email,
      name,
      password_hash: await hashPassword(password),
      role,
      status: "active",
      must_change_password: true,
      approved_at: ctx.now(),
      created_at: ctx.now(),
    });
  }
  await envModel(ctx);
}

/** The model from .env, kept in step with it on every start. */
async function envModel(ctx: Ctx): Promise<void> {
  const s = ctx.settings;
  if (!s.LLM_API_URL) return;
  const rows = await ctx.db.select().from(llmProviders);
  const existing = rows.find((r) => (r.settings_json ?? {}).source === "env");
  const values = {
    name: s.LLM_DISPLAY_NAME || "Qwen on NJ server",
    kind: s.LLM_PROVIDER || "vllm",
    base_url: s.LLM_API_URL.replace(/\/+$/, ""),
    model: s.LLM_MODEL,
    settings_json: { ...(existing?.settings_json ?? {}), source: "env", vision: s.LLM_READS_IMAGES },
    ...(s.LLM_API_KEY ? { api_key_encrypted: encrypt(s.LLM_API_KEY, keySecret(s)) } : {}),
  };
  if (existing) await ctx.db.update(llmProviders).set(values).where(eq(llmProviders.id, existing.id));
  else await ctx.db.insert(llmProviders).values({ ...values, is_active: !rows.some((r) => r.is_active) });
}
