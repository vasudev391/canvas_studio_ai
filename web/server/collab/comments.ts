/** Comments on a chat's screens, pinned to a point (x, y from 0 to 1), with replies. */
import { and, asc, eq, isNull } from "drizzle-orm";
import type { Ctx } from "../context";
import { comments, users, type Chat, type User } from "../db/schema";
import { HttpError } from "../errors";
import { iso } from "../users/json";
import { chatAccess } from "./access";

type Comment = typeof comments.$inferSelect;
const NOT_FOUND = "That comment wasn't found.";

async function commentJson(ctx: Ctx, cm: Comment) {
  const [a] = await ctx.db.select({ name: users.name, email: users.email }).from(users).where(eq(users.id, cm.author_id));
  return {
    id: cm.id,
    chat_id: cm.chat_id,
    revision: cm.revision,
    parent_id: cm.parent_id,
    author_id: cm.author_id,
    author_name: a?.name ?? "",
    author_email: a?.email ?? "",
    body: cm.body,
    x: cm.x,
    y: cm.y,
    resolved: cm.resolved_at !== null,
    created_at: iso(cm.created_at),
  };
}

export async function list(ctx: Ctx, user: User, chatId: string) {
  const [c] = await chatAccess(ctx, user, chatId);
  const rows = await ctx.db
    .select()
    .from(comments)
    .where(and(eq(comments.chat_id, c.id), isNull(comments.deleted_at)))
    .orderBy(asc(comments.created_at), asc(comments.id));
  return { comments: await Promise.all(rows.map((r) => commentJson(ctx, r))) };
}

export async function add(
  ctx: Ctx,
  user: User,
  chatId: string,
  body: { body: string; revision?: string | null; parent_id?: string | null; x?: number | null; y?: number | null },
) {
  const [c, perm] = await chatAccess(ctx, user, chatId);
  if (perm === "view") throw new HttpError(403, "You can view this chat but not comment on it.");
  const text = body.body.trim();
  if (!text) throw new HttpError(422, "Write something first.");
  if (body.parent_id) {
    const [parent] = await ctx.db.select().from(comments).where(eq(comments.id, body.parent_id));
    if (!parent || parent.chat_id !== c.id || parent.deleted_at) throw new HttpError(404, NOT_FOUND);
  }
  const [cm] = await ctx.db
    .insert(comments)
    .values({
      chat_id: c.id,
      revision: body.revision ?? null,
      parent_id: body.parent_id ?? null,
      author_id: user.id,
      body: text,
      x: body.x ?? null,
      y: body.y ?? null,
    })
    .returning();
  return commentJson(ctx, cm);
}

async function commentFor(ctx: Ctx, user: User, id: string): Promise<[Comment, Chat]> {
  const [cm] = await ctx.db.select().from(comments).where(eq(comments.id, id));
  if (!cm || cm.deleted_at) throw new HttpError(404, NOT_FOUND);
  const [c] = await chatAccess(ctx, user, cm.chat_id);
  return [cm, c];
}

export async function setResolved(ctx: Ctx, user: User, id: string, resolved: boolean) {
  const [cm, c] = await commentFor(ctx, user, id);
  if (user.id !== c.user_id && user.id !== cm.author_id) throw new HttpError(403, "Only the chat owner or the comment's author can do this.");
  const [updated] = await ctx.db
    .update(comments)
    .set(resolved ? { resolved_at: ctx.now(), resolved_by: user.id } : { resolved_at: null, resolved_by: null })
    .where(eq(comments.id, id))
    .returning();
  return commentJson(ctx, updated);
}

export async function remove(ctx: Ctx, user: User, id: string) {
  const [cm] = await commentFor(ctx, user, id);
  if (cm.author_id !== user.id) throw new HttpError(403, "Only the author can delete a comment.");
  await ctx.db.update(comments).set({ deleted_at: ctx.now() }).where(eq(comments.id, id));
}
