import { asc, eq } from "drizzle-orm";
import { z } from "zod";
import * as audit from "../audit";
import type { Ctx } from "../context";
import { llmProviders, userLimits, type User } from "../db/schema";
import { HttpError } from "../errors";
import { encrypt, keySecret } from "./secrets";

export type ProviderRow = typeof llmProviders.$inferSelect;

/** Extra fields (temperature, paths, headers…) are kept in settings_json. */
export const ProviderIn = z.looseObject({
  name: z.string().max(120),
  kind: z.string().default("openAiCompatible"),
  base_url: z.string().max(500),
  model: z.string().max(200).default(""),
  api_key: z.string().nullable().optional(),
});
export type ProviderInput = z.infer<typeof ProviderIn>;
export const IdIn = z.object({ id: z.string() });

const NOT_SETTINGS = new Set(["id", "has_api_key", "last_test", "api_key", "name", "kind", "base_url", "model"]);

export function providerJson(p: ProviderRow) {
  return { ...(p.settings_json ?? {}), id: p.id, name: p.name, kind: p.kind, base_url: p.base_url, model: p.model, has_api_key: Boolean(p.api_key_encrypted) };
}

function applied(ctx: Ctx, current: Pick<ProviderRow, "settings_json">, body: ProviderInput) {
  const extra = Object.fromEntries(Object.entries(body).filter(([k]) => !NOT_SETTINGS.has(k)));
  return {
    name: body.name,
    kind: body.kind,
    base_url: body.base_url,
    model: body.model,
    settings_json: { ...(current.settings_json ?? {}), ...extra },
    // undefined/null: keep the key; empty string clears it.
    ...(typeof body.api_key === "string" ? { api_key_encrypted: encrypt(body.api_key, keySecret(ctx.settings)) } : {}),
  };
}

const notFound = () => new HttpError(404, "That AI model wasn't found.");

async function byId(ctx: Ctx, id: string): Promise<ProviderRow> {
  const [p] = await ctx.db.select().from(llmProviders).where(eq(llmProviders.id, id));
  if (!p) throw notFound();
  return p;
}

/** The chosen model (or the active one), checked against the user's allowed models. */
export async function getProvider(ctx: Ctx, providerId: string | null | undefined, user?: Pick<User, "id">): Promise<ProviderRow> {
  let [p] = providerId ? await ctx.db.select().from(llmProviders).where(eq(llmProviders.id, providerId)) : [];
  p ??= (await ctx.db.select().from(llmProviders).where(eq(llmProviders.is_active, true)))[0];
  if (!p) throw new HttpError(422, "No AI model is set up yet. Ask an admin to add one.");
  if (user) {
    const [limit] = await ctx.db.select().from(userLimits).where(eq(userLimits.user_id, user.id));
    const allowed = limit?.allowed_provider_ids;
    if (allowed?.length && !allowed.includes(p.id)) throw new HttpError(403, "Your account can't use this AI model. Ask an admin.");
  }
  return p;
}

export async function list(ctx: Ctx) {
  const rows = await ctx.db.select().from(llmProviders).orderBy(asc(llmProviders.name));
  return { providers: rows.map(providerJson), active_id: rows.find((p) => p.is_active)?.id ?? null };
}

const summary = (p: Pick<ProviderRow, "name" | "base_url" | "model">) => ({ name: p.name, base_url: p.base_url, model: p.model });

export async function create(ctx: Ctx, admin: User, body: ProviderInput, ip = "") {
  const [p] = await ctx.db
    .insert(llmProviders)
    .values({ ...applied(ctx, { settings_json: {} }, body), created_by: admin.id })
    .returning();
  await audit.log(ctx, admin.id, "model.create", "llm_provider", p.id, { after: summary(p), ip });
  return providerJson(p);
}

export async function edit(ctx: Ctx, admin: User, id: string, body: ProviderInput, ip = "") {
  const before = await byId(ctx, id);
  const [p] = await ctx.db.update(llmProviders).set(applied(ctx, before, body)).where(eq(llmProviders.id, id)).returning();
  await audit.log(ctx, admin.id, "model.update", "llm_provider", p.id, { before: summary(before), after: summary(p), ip });
  return providerJson(p);
}

export async function remove(ctx: Ctx, admin: User, id: string, ip = "") {
  const p = await byId(ctx, id);
  await audit.log(ctx, admin.id, "model.delete", "llm_provider", p.id, { before: { name: p.name }, ip });
  await ctx.db.delete(llmProviders).where(eq(llmProviders.id, id));
}

export async function setActive(ctx: Ctx, admin: User, id: string, ip = "") {
  const p = await byId(ctx, id);
  await ctx.db.update(llmProviders).set({ is_active: false });
  await ctx.db.update(llmProviders).set({ is_active: true }).where(eq(llmProviders.id, id));
  await audit.log(ctx, admin.id, "model.activate", "llm_provider", p.id, { after: { name: p.name }, ip });
}

/** Tries a model server with unsaved settings (and the saved key, when editing one). */
export async function test(ctx: Ctx, body: ProviderInput) {
  const id = typeof body.id === "string" ? body.id : null;
  const [saved] = id ? await ctx.db.select().from(llmProviders).where(eq(llmProviders.id, id)) : [];
  const base = { settings_json: { ...(saved?.settings_json ?? {}) }, api_key_encrypted: saved?.api_key_encrypted ?? "" };
  const p = { ...base, ...applied(ctx, base, body) };
  return { ...(await ctx.llmProbe(p)), at: ctx.now().toISOString() };
}
