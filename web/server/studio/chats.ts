import { and, desc, eq, isNull } from "drizzle-orm";
import { ownChat, visibleStyle } from "../collab/access";
import type { Ctx } from "../context";
import { chats, type User } from "../db/schema";
import { ownProject } from "../projects";
import { latestLayers, visibleKit } from "../kits/service";
import { HttpError } from "../errors";
import { chatJson } from "./json";
import { insertRow } from "../db/rows";

export async function list(ctx: Ctx, user: User) {
  const rows = await ctx.db
    .select()
    .from(chats)
    .where(and(eq(chats.user_id, user.id), isNull(chats.deleted_at)))
    .orderBy(desc(chats.updated_at));
  return { chats: await Promise.all(rows.map((c) => chatJson(ctx, c))) };
}

export async function create(
  ctx: Ctx,
  user: User,
  body: { title: string; project_id?: string | null; style_id?: string | null; kit_id?: string | null; input: string },
) {
  if (body.project_id) await ownProject(ctx, user, body.project_id);
  if (body.style_id) await visibleStyle(ctx, user, body.style_id);
  // A kit chat is pinned to the kit's latest version and starts the strict workflow.
  const kit = body.kit_id ? await visibleKit(ctx, user, body.kit_id) : null;
  if (kit && !kit.latest_version) throw new HttpError(422, "That kit has no saved version yet.");
  const now = ctx.now();
  const c = await insertRow(ctx.db, chats, {
      user_id: user.id,
      project_id: body.project_id ?? null,
      style_id: body.style_id ?? null,
      kit_id: kit?.id ?? null,
      kit_version: kit?.latest_version ?? null,
      kit_layers: kit ? await latestLayers(ctx, kit.id) : null,
      stage: kit ? "requirement" : "",
      title: body.title.trim() || "Untitled",
      input_kind: body.input,
      created_at: now,
      updated_at: now,
    });
  return chatJson(ctx, c);
}

export async function get(ctx: Ctx, user: User, chatId: string) {
  return chatJson(ctx, await ownChat(ctx, user, chatId));
}

export async function patch(ctx: Ctx, user: User, chatId: string, body: { title?: string | null; archived?: boolean | null }) {
  const c = await ownChat(ctx, user, chatId);
  await ctx.db
    .update(chats)
    .set({
      ...(body.title != null ? { title: body.title.trim() || c.title } : {}),
      ...(body.archived != null ? { archived: body.archived } : {}),
    })
    .where(eq(chats.id, c.id));
}

export async function remove(ctx: Ctx, user: User, chatId: string) {
  const c = await ownChat(ctx, user, chatId);
  await ctx.db.update(chats).set({ deleted_at: ctx.now() }).where(eq(chats.id, c.id));
}
