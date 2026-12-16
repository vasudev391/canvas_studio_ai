import { and, count, desc, eq, isNull } from "drizzle-orm";
import type { Ctx } from "../context";
import { chats, designProfiles, projects, type User } from "../db/schema";
import { HttpError } from "../errors";
import { projectJson } from "../studio/json";
import type { FileInput } from "../studio/schemas";
import { insertRow } from "../db/rows";
import { scanProject } from "./scan";

export async function ownProject(ctx: Ctx, user: Pick<User, "id">, projectId: string) {
  const [p] = await ctx.db.select().from(projects).where(eq(projects.id, projectId));
  if (!p || p.owner_id !== user.id || p.deleted_at) throw new HttpError(404, "That project wasn't found.");
  return p;
}

export async function list(ctx: Ctx, user: User) {
  const rows = await ctx.db
    .select()
    .from(projects)
    .where(and(eq(projects.owner_id, user.id), isNull(projects.deleted_at)))
    .orderBy(desc(projects.created_at));
  const counts = new Map(
    (await ctx.db.select({ id: chats.project_id, n: count() }).from(chats).where(isNull(chats.deleted_at)).groupBy(chats.project_id)).map(
      (r) => [r.id, Number(r.n)],
    ),
  );
  return { projects: rows.map((p) => projectJson(p, counts.get(p.id) ?? 0)) };
}

export async function create(ctx: Ctx, user: User, body: { name: string; profile?: Record<string, unknown> | null; state_management: string; files: FileInput[] }) {
  // No profile from the client: read it from the uploaded Dart files here.
  const scanned = body.profile ? null : scanProject(body.files.map((f) => ({ name: f.name, text: f.text ?? "" })));
  if (scanned && !scanned.profile.scanned_files) throw new HttpError(422, "No Dart files were sent. Choose your project's lib folder (and pubspec.yaml).");
  const profile = body.profile ?? scanned!.profile;
  const stateManagement = body.state_management || scanned?.state_management || "";
  const widgets = Array.isArray(profile.widgets) ? profile.widgets : [];
  const p = await insertRow(ctx.db, projects, { owner_id: user.id, name: body.name.trim(), state_management: stateManagement, widget_count: widgets.length, created_at: ctx.now() });
  await ctx.db.insert(designProfiles).values({
    project_id: p.id,
    profile_json: profile,
    scanned_files: Number(profile.scanned_files ?? body.files.length),
  });
  return projectJson(p);
}

export async function profile(ctx: Ctx, user: User, projectId: string) {
  await ownProject(ctx, user, projectId);
  const [row] = await ctx.db.select().from(designProfiles).where(eq(designProfiles.project_id, projectId));
  return row?.profile_json ?? {};
}

export async function setReuse(ctx: Ctx, user: User, projectId: string, widget: string, reuse: boolean) {
  await ownProject(ctx, user, projectId);
  const [row] = await ctx.db.select().from(designProfiles).where(eq(designProfiles.project_id, projectId));
  if (!row) throw new HttpError(404, "That project has no design profile.");
  const p = { ...(row.profile_json ?? {}) };
  const widgets = Array.isArray(p.widgets) ? (p.widgets as Record<string, unknown>[]) : [];
  p.widgets = widgets.map((w) => (w.name === widget ? { ...w, reuse } : w));
  await ctx.db.update(designProfiles).set({ profile_json: p }).where(eq(designProfiles.project_id, projectId));
}

export async function remove(ctx: Ctx, user: User, projectId: string) {
  await ownProject(ctx, user, projectId);
  await ctx.db.update(projects).set({ deleted_at: ctx.now() }).where(eq(projects.id, projectId));
}
