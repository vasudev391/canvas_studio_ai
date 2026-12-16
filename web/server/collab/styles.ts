/** Shared design styles: private to their owner or shared with everyone; admins mark official ones. */
import { and, count, desc, eq, inArray, isNull, or } from "drizzle-orm";
import { log } from "../audit";
import { isAdmin } from "../auth/service";
import type { Ctx } from "../context";
import { chats, designProfiles, projects, styles, users, type User } from "../db/schema";
import { HttpError } from "../errors";
import { iso } from "../users/json";
import { STYLE_404 } from "./access";

type Style = typeof styles.$inferSelect;

export const styleJson = (s: Style, ownerName: string, useCount: number) => ({
  id: s.id,
  name: s.name,
  description: s.description,
  owner_id: s.owner_id,
  owner_name: ownerName,
  source_project_id: s.source_project_id,
  profile: s.profile_json ?? {},
  version: s.version,
  visibility: s.visibility,
  is_official: s.is_official,
  use_count: useCount,
  created_at: iso(s.created_at),
  updated_at: iso(s.updated_at),
});

async function styleUseCounts(ctx: Ctx, ids: string[]): Promise<Map<string, number>> {
  if (!ids.length) return new Map();
  const rows = await ctx.db
    .select({ id: chats.style_id, n: count(chats.id) })
    .from(chats)
    .where(and(inArray(chats.style_id, ids), isNull(chats.deleted_at)))
    .groupBy(chats.style_id);
  return new Map(rows.map((r) => [r.id!, Number(r.n)]));
}

async function out(ctx: Ctx, s: Style) {
  const [owner] = await ctx.db.select({ name: users.name }).from(users).where(eq(users.id, s.owner_id));
  return styleJson(s, owner?.name ?? "", (await styleUseCounts(ctx, [s.id])).get(s.id) ?? 0);
}

async function byId(ctx: Ctx, id: string): Promise<Style | undefined> {
  const [s] = await ctx.db.select().from(styles).where(eq(styles.id, id));
  return s && !s.deleted_at ? s : undefined;
}

async function ownStyle(ctx: Ctx, user: User, id: string): Promise<Style> {
  const s = await byId(ctx, id);
  if (!s || s.owner_id !== user.id) throw new HttpError(404, STYLE_404);
  return s;
}

export async function list(ctx: Ctx, user: User) {
  const rows = await ctx.db
    .select()
    .from(styles)
    .where(and(isNull(styles.deleted_at), or(eq(styles.owner_id, user.id), eq(styles.visibility, "everyone"))))
    .orderBy(desc(styles.is_official), desc(styles.updated_at));
  const counts = await styleUseCounts(ctx, rows.map((s) => s.id));
  const ownerIds = [...new Set(rows.map((s) => s.owner_id))];
  const owners = new Map(
    ownerIds.length ? (await ctx.db.select({ id: users.id, name: users.name }).from(users).where(inArray(users.id, ownerIds))).map((u) => [u.id, u.name]) : [],
  );
  return { styles: rows.map((s) => styleJson(s, owners.get(s.owner_id) ?? "", counts.get(s.id) ?? 0)) };
}

export async function create(
  ctx: Ctx,
  user: User,
  body: { name: string; description: string; source_project_id?: string | null; profile?: Record<string, unknown> | null; visibility: string },
  ip = "",
) {
  let profile = body.profile ?? {};
  if (body.source_project_id) {
    const [p] = await ctx.db.select().from(projects).where(eq(projects.id, body.source_project_id));
    if (!p || p.owner_id !== user.id || p.deleted_at) throw new HttpError(404, "That project wasn't found.");
    const [row] = await ctx.db.select().from(designProfiles).where(eq(designProfiles.project_id, p.id));
    profile = { ...(row?.profile_json ?? {}) };
  }
  const [s] = await ctx.db
    .insert(styles)
    .values({
      owner_id: user.id,
      name: body.name.trim(),
      description: body.description.trim(),
      source_project_id: body.source_project_id ?? null,
      profile_json: profile,
      visibility: body.visibility,
    })
    .returning();
  await log(ctx, user.id, "style.publish", "style", s.id, { after: { name: s.name, visibility: s.visibility }, ip });
  return out(ctx, s);
}

export async function edit(
  ctx: Ctx,
  user: User,
  id: string,
  body: { name?: string | null; description?: string | null; profile?: Record<string, unknown> | null; visibility?: string | null },
) {
  const s = await ownStyle(ctx, user, id);
  const set: Partial<Style> = {};
  if (body.name != null) set.name = body.name.trim();
  if (body.description != null) set.description = body.description.trim();
  if (body.visibility != null) set.visibility = body.visibility;
  if (body.profile != null && JSON.stringify(body.profile) !== JSON.stringify(s.profile_json)) {
    set.profile_json = body.profile;
    set.version = s.version + 1;
  }
  if (!Object.keys(set).length) return out(ctx, s);
  const [updated] = await ctx.db.update(styles).set(set).where(eq(styles.id, id)).returning();
  return out(ctx, updated);
}

export async function remove(ctx: Ctx, user: User, id: string, ip = "") {
  const s = await byId(ctx, id);
  if (!s || (s.owner_id !== user.id && !isAdmin(user))) throw new HttpError(404, STYLE_404);
  await ctx.db.update(styles).set({ deleted_at: ctx.now() }).where(eq(styles.id, id));
  await log(ctx, user.id, "style.delete", "style", s.id, { before: { name: s.name }, ip });
}

export async function setOfficial(ctx: Ctx, admin: User, id: string, official: boolean, ip = "") {
  const s = await byId(ctx, id);
  if (!s) throw new HttpError(404, STYLE_404);
  if (s.visibility !== "everyone" && official) throw new HttpError(422, "Only a style shared with everyone can be official.");
  const [updated] = await ctx.db.update(styles).set({ is_official: official }).where(eq(styles.id, id)).returning();
  await log(ctx, admin.id, "style.official", "style", s.id, { before: { official: s.is_official }, after: { official }, ip });
  return out(ctx, updated);
}
