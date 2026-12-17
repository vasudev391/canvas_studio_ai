/**
 * Kits: create from a zip, save new versions, share, mark official, and resolve the
 * layers a chat follows. Visibility follows Styles: the owner, or everyone when shared.
 */
import { and, desc, eq, inArray, isNull, lte, or } from "drizzle-orm";
import { log } from "../audit";
import type { Ctx } from "../context";
import { insertRow, updateRow } from "../db/rows";
import { kitVersions, kits, users, type Kit, type KitVersion, type User } from "../db/schema";
import { HttpError } from "../errors";
import { iso } from "../users/json";
import { resolveKit } from "./resolve";
import * as storage from "./storage";
import type { KitManifest, ResolvedKit } from "./types";

export const KIT_404 = "That kit wasn't found.";

export function kitJson(k: Kit, ownerName: string) {
  return {
    id: k.id,
    name: k.name,
    description: k.description,
    layer: k.layer,
    app: k.app,
    module: k.module,
    parent_ids: k.parent_ids ?? [],
    owner_id: k.owner_id,
    owner_name: ownerName,
    visibility: k.visibility,
    is_official: k.is_official,
    latest_version: k.latest_version,
    created_at: iso(k.created_at),
    updated_at: iso(k.updated_at),
  };
}

async function byId(ctx: Ctx, id: string): Promise<Kit | undefined> {
  const [k] = await ctx.db.select().from(kits).where(eq(kits.id, id));
  return k && !k.deleted_at ? k : undefined;
}

const canSee = (k: Kit, user: Pick<User, "id">) => k.owner_id === user.id || k.visibility === "everyone";

/** A kit the user may use (own or shared with everyone), else 404. */
export async function visibleKit(ctx: Ctx, user: Pick<User, "id">, id: string): Promise<Kit> {
  const k = await byId(ctx, id);
  if (!k || !canSee(k, user)) throw new HttpError(404, KIT_404);
  return k;
}

async function ownKit(ctx: Ctx, user: Pick<User, "id">, id: string): Promise<Kit> {
  const k = await byId(ctx, id);
  if (!k || k.owner_id !== user.id) throw new HttpError(404, KIT_404);
  return k;
}

export async function versionRow(ctx: Ctx, kitId: string, version: number): Promise<KitVersion> {
  const [v] = await ctx.db.select().from(kitVersions).where(and(eq(kitVersions.kit_id, kitId), eq(kitVersions.version, version)));
  if (!v) throw new HttpError(404, "That kit version wasn't found.");
  return v;
}

const manifestOf = (v: KitVersion) => v.manifest_json as unknown as KitManifest;

async function ownerName(ctx: Ctx, id: string) {
  const [o] = await ctx.db.select({ name: users.name }).from(users).where(eq(users.id, id));
  return o?.name ?? "";
}

async function detail(ctx: Ctx, k: Kit, version = k.latest_version) {
  const v = version ? await versionRow(ctx, k.id, version) : null;
  return {
    ...kitJson(k, await ownerName(ctx, k.owner_id)),
    version: v?.version ?? 0,
    manifest: v ? manifestOf(v) : null,
    files: v ? Object.keys(storage.readAll(v.storage_path)).sort() : [],
  };
}

export async function list(ctx: Ctx, user: User) {
  const rows = await ctx.db
    .select()
    .from(kits)
    .where(and(isNull(kits.deleted_at), or(eq(kits.owner_id, user.id), eq(kits.visibility, "everyone"))))
    .orderBy(desc(kits.is_official), desc(kits.updated_at));
  const ids = [...new Set(rows.map((k) => k.owner_id))];
  const names = new Map(ids.length ? (await ctx.db.select({ id: users.id, name: users.name }).from(users).where(inArray(users.id, ids))).map((u) => [u.id, u.name]) : []);
  return { kits: rows.map((k) => kitJson(k, names.get(k.owner_id) ?? "")) };
}

export async function get(ctx: Ctx, user: User, id: string, version?: number) {
  const k = await visibleKit(ctx, user, id);
  return detail(ctx, k, version ?? k.latest_version);
}

/** Turns parent kit names from kit.json into ids of kits this user can see. */
async function parentIds(ctx: Ctx, user: User, names: string[]): Promise<string[]> {
  if (!names.length) return [];
  const { kits: visible } = await list(ctx, user);
  return names.map((n) => {
    const found = visible.find((k) => k.name === n && k.owner_id === user.id) ?? visible.find((k) => k.name === n);
    if (!found) throw new HttpError(422, `Parent kit "${n}" wasn't found. Import it first.`);
    return found.id;
  });
}

/** Writes a new version from the whole file set and returns the kit. */
async function saveVersion(ctx: Ctx, user: User, k: Kit, files: storage.Files) {
  const version = k.latest_version + 1;
  const { manifest } = storage.manifestFromFiles(files, k.id, version);
  const dir = storage.writeVersion(ctx.settings.STORAGE_DIR, k.id, version, files);
  await insertRow(ctx.db, kitVersions, { kit_id: k.id, version, manifest_json: manifest as unknown as Record<string, unknown>, storage_path: dir, created_by: user.id, created_at: ctx.now() });
  return updateRow(ctx.db, kits, k.id, { latest_version: version, updated_at: ctx.now() });
}

/** A whole bundle as a zip: a new kit, or a new version of `kit_id`. */
export async function importZip(ctx: Ctx, user: User, body: { zip: string; visibility?: string; kit_id?: string | null }, ip = "") {
  const files = await storage.unzip(body.zip);
  const { info } = storage.manifestFromFiles(files);
  if (body.kit_id) {
    const k = await ownKit(ctx, user, body.kit_id);
    return detail(ctx, await saveVersion(ctx, user, k, files));
  }
  return createWithFiles(ctx, user, info, files, body.visibility ?? "private", ip);
}

export async function createWithFiles(ctx: Ctx, user: User, info: storage.KitInfo, files: storage.Files, visibility: string, ip = "", parents?: string[]) {
  const k = await insertRow(ctx.db, kits, {
    owner_id: user.id,
    name: info.name.slice(0, 120),
    description: info.description,
    layer: info.layer,
    app: info.app.slice(0, 80),
    module: info.module.slice(0, 80),
    parent_ids: parents ?? (await parentIds(ctx, user, info.parents)),
    visibility: visibility === "everyone" ? "everyone" : "private",
    created_at: ctx.now(),
    updated_at: ctx.now(),
  });
  const saved = await saveVersion(ctx, user, k, files);
  await log(ctx, user.id, "kit.publish", "kit", k.id, { after: { name: k.name, layer: k.layer, visibility: k.visibility }, ip });
  return detail(ctx, saved);
}

/** Changed files on top of the latest version (text as UTF-8, binary as data URLs); `remove` drops files. */
export async function newVersion(ctx: Ctx, user: User, id: string, body: { files: Record<string, string>; remove: string[] }) {
  const k = await ownKit(ctx, user, id);
  const prev = k.latest_version ? storage.readAll((await versionRow(ctx, k.id, k.latest_version)).storage_path) : {};
  const files: storage.Files = { ...prev };
  for (const rel of body.remove) delete files[storage.safePath(rel)];
  for (const [rel, text] of Object.entries(body.files)) {
    const m = /^data:[^;]*;base64,(.*)$/.exec(text);
    files[storage.safePath(rel)] = m ? Buffer.from(m[1], "base64") : Buffer.from(text, "utf8");
  }
  return detail(ctx, await saveVersion(ctx, user, k, files));
}

export async function edit(ctx: Ctx, user: User, id: string, body: { name?: string | null; description?: string | null; visibility?: string | null }) {
  const k = await ownKit(ctx, user, id);
  const set: Partial<Kit> = {};
  if (body.name != null) set.name = body.name.trim().slice(0, 120);
  if (body.description != null) set.description = body.description.trim();
  if (body.visibility != null) set.visibility = body.visibility === "everyone" ? "everyone" : "private";
  return detail(ctx, Object.keys(set).length ? await updateRow(ctx.db, kits, id, set) : k);
}

export async function exportZip(ctx: Ctx, user: User, id: string, version?: number): Promise<{ name: string; body: Buffer }> {
  const k = await visibleKit(ctx, user, id);
  const v = await versionRow(ctx, k.id, version ?? k.latest_version);
  return { name: `${k.name.replace(/[^\w.-]+/g, "_")}-v${v.version}.zip`, body: await storage.zipFiles(storage.readAll(v.storage_path)) };
}

export async function file(ctx: Ctx, user: User, id: string, rel: string, version?: number): Promise<Buffer> {
  const k = await visibleKit(ctx, user, id);
  const v = await versionRow(ctx, k.id, version ?? k.latest_version);
  return storage.readFile(v.storage_path, rel);
}

export async function remove(ctx: Ctx, user: User, id: string, ip = "") {
  const k = await byId(ctx, id);
  if (!k || k.owner_id !== user.id) throw new HttpError(404, KIT_404);
  await ctx.db.update(kits).set({ deleted_at: ctx.now() }).where(eq(kits.id, id));
  await log(ctx, user.id, "kit.delete", "kit", k.id, { before: { name: k.name }, ip });
}

export async function setOfficial(ctx: Ctx, admin: User, id: string, official: boolean, ip = "") {
  const k = await byId(ctx, id);
  if (!k) throw new HttpError(404, KIT_404);
  if (official && k.visibility !== "everyone") throw new HttpError(422, "Only a kit shared with everyone can be official.");
  const updated = await updateRow(ctx.db, kits, id, { is_official: official });
  await log(ctx, admin.id, "kit.official", "kit", k.id, { before: { official: k.is_official }, after: { official }, ip });
  return kitJson(updated, await ownerName(ctx, updated.owner_id));
}

/**
 * The kit a chat follows: this kit at `version`, plus every layer it builds on, each at its
 * pinned version in `pins` (a chat pins every layer), else the newest version that existed
 * when `version` was saved (so old chats stay stable).
 * Deleted kits still resolve: a chat pinned to them keeps working.
 */
export async function resolvedFor(ctx: Ctx, kitId: string, version: number, pins?: Record<string, number> | null): Promise<ResolvedKit> {
  const top = await versionRow(ctx, kitId, version);
  const asOf = top.created_at;
  const pinned = async (id: string) => (pins?.[id] ? (await ctx.db.select().from(kitVersions).where(and(eq(kitVersions.kit_id, id), eq(kitVersions.version, pins[id]))))[0] : undefined);
  const layers: KitManifest[] = [];
  const seen = new Set<string>();
  const visit = async (id: string, v?: KitVersion) => {
    if (seen.has(id)) return;
    seen.add(id);
    const [k] = await ctx.db.select().from(kits).where(eq(kits.id, id));
    if (!k) return;
    const row =
      v ??
      (await pinned(id)) ??
      (await ctx.db.select().from(kitVersions).where(and(eq(kitVersions.kit_id, id), lte(kitVersions.created_at, asOf))).orderBy(desc(kitVersions.version)).limit(1))[0];
    if (!row) return;
    layers.push({ ...manifestOf(row), id: k.id, version: row.version });
    for (const p of k.parent_ids ?? []) await visit(p);
  };
  await visit(kitId, top);
  return resolveKit(layers);
}

/** Where a resolved kit's files live, for reading widget.html and fonts. */
export async function fileReader(ctx: Ctx, kit: ResolvedKit): Promise<(rel: string) => Buffer | null> {
  const dirs: string[] = [];
  for (const l of [...kit.layers].reverse()) dirs.push((await versionRow(ctx, l.id, l.version)).storage_path);
  return (rel) => {
    for (const d of dirs) {
      try {
        return storage.readFile(d, rel);
      } catch {
        /* try the next layer */
      }
    }
    return null;
  };
}

/** The newest version of a kit and of every layer under it: what a new chat, or a move to latest, pins. */
export async function latestLayers(ctx: Ctx, kitId: string): Promise<Record<string, number>> {
  const out: Record<string, number> = {};
  const visit = async (id: string) => {
    if (id in out) return;
    const [k] = await ctx.db.select().from(kits).where(eq(kits.id, id));
    if (!k || !k.latest_version) return;
    out[id] = k.latest_version;
    for (const p of k.parent_ids ?? []) await visit(p);
  };
  await visit(kitId);
  return out;
}
