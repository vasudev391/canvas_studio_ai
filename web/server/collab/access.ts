import { and, eq, isNull } from "drizzle-orm";
import type { Ctx } from "../context";
import { chatShares, chats, styles, type Chat, type User } from "../db/schema";
import { HttpError } from "../errors";

export const STYLE_404 = "That style wasn't found.";
export const CHAT_404 = "That chat wasn't found.";

export type Permission = "owner" | "comment" | "view";

/** The chat and what [user] may do with it, or 404 (a chat they can't see doesn't exist for them). */
export async function chatAccess(ctx: Ctx, user: Pick<User, "id">, chatId: string): Promise<[Chat, Permission]> {
  const [c] = await ctx.db.select().from(chats).where(eq(chats.id, chatId));
  if (!c || c.deleted_at) throw new HttpError(404, CHAT_404);
  if (c.user_id === user.id) return [c, "owner"];
  const [share] = await ctx.db
    .select()
    .from(chatShares)
    .where(and(eq(chatShares.chat_id, c.id), eq(chatShares.user_id, user.id), isNull(chatShares.revoked_at)));
  if (!share) throw new HttpError(404, CHAT_404);
  return [c, share.permission as Permission];
}

export async function ownChat(ctx: Ctx, user: Pick<User, "id">, chatId: string): Promise<Chat> {
  const [c, perm] = await chatAccess(ctx, user, chatId);
  if (perm !== "owner") throw new HttpError(404, CHAT_404);
  return c;
}

export async function visibleStyle(ctx: Ctx, user: Pick<User, "id">, styleId: string) {
  const [s] = await ctx.db.select().from(styles).where(eq(styles.id, styleId));
  if (!s || s.deleted_at || (s.owner_id !== user.id && s.visibility !== "everyone")) throw new HttpError(404, STYLE_404);
  return s;
}
