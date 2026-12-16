/** Sharing a chat with a colleague (view or comment), and forking a shared chat. */
import { and, asc, desc, eq, isNull } from "drizzle-orm";
import { log } from "../audit";
import { normalizeEmail } from "../auth/passwords";
import type { Ctx } from "../context";
import { chatShares, chats, messages, revisions, styles, users, type User } from "../db/schema";
import { HttpError } from "../errors";
import * as htmlFiles from "../files/html";
import { chatJson } from "../studio/json";
import { iso } from "../users/json";
import { chatAccess, ownChat } from "./access";

type Share = typeof chatShares.$inferSelect;

async function shareJson(ctx: Ctx, sh: Share) {
  const [u] = await ctx.db.select().from(users).where(eq(users.id, sh.user_id));
  return { id: sh.id, user_id: sh.user_id, email: u?.email ?? "", name: u?.name ?? "", permission: sh.permission, created_at: iso(sh.created_at) };
}

export async function list(ctx: Ctx, user: User, chatId: string) {
  const c = await ownChat(ctx, user, chatId);
  const rows = await ctx.db
    .select()
    .from(chatShares)
    .where(and(eq(chatShares.chat_id, c.id), isNull(chatShares.revoked_at)))
    .orderBy(asc(chatShares.created_at));
  return { shares: await Promise.all(rows.map((r) => shareJson(ctx, r))) };
}

export async function share(ctx: Ctx, user: User, chatId: string, body: { email: string; permission: string }, ip = "") {
  const c = await ownChat(ctx, user, chatId);
  const email = normalizeEmail(body.email);
  if (email === user.email) throw new HttpError(422, "You already own this chat.");
  const [target] = await ctx.db
    .select()
    .from(users)
    .where(and(eq(users.email, email), eq(users.status, "active"), isNull(users.deleted_at)));
  if (!target) throw new HttpError(404, "No active account uses that email.");
  const [existing] = await ctx.db
    .select()
    .from(chatShares)
    .where(and(eq(chatShares.chat_id, c.id), eq(chatShares.user_id, target.id), isNull(chatShares.revoked_at)));
  const [sh] = existing
    ? await ctx.db.update(chatShares).set({ permission: body.permission }).where(eq(chatShares.id, existing.id)).returning()
    : await ctx.db.insert(chatShares).values({ chat_id: c.id, user_id: target.id, permission: body.permission, created_by: user.id }).returning();
  await log(ctx, user.id, "chat.share", "chat", c.id, { after: { with: email, permission: body.permission }, ip });
  return shareJson(ctx, sh);
}

export async function unshare(ctx: Ctx, user: User, shareId: string, ip = "") {
  const [sh] = await ctx.db.select().from(chatShares).where(eq(chatShares.id, shareId));
  if (!sh || sh.revoked_at) throw new HttpError(404, "That share wasn't found.");
  const c = await ownChat(ctx, user, sh.chat_id);
  await ctx.db.update(chatShares).set({ revoked_at: ctx.now() }).where(eq(chatShares.id, sh.id));
  const [target] = await ctx.db.select({ email: users.email }).from(users).where(eq(users.id, sh.user_id));
  await log(ctx, user.id, "chat.unshare", "chat", c.id, { before: { with: target?.email ?? "" }, ip });
}

export async function sharedWithMe(ctx: Ctx, user: User) {
  const rows = await ctx.db
    .select({ chat: chats, share: chatShares, owner: users })
    .from(chats)
    .innerJoin(chatShares, eq(chatShares.chat_id, chats.id))
    .innerJoin(users, eq(users.id, chats.user_id))
    .where(and(eq(chatShares.user_id, user.id), isNull(chatShares.revoked_at), isNull(chats.deleted_at)))
    .orderBy(desc(chats.updated_at));
  const out = [];
  for (const { chat, share: sh, owner } of rows) {
    const [last] = await ctx.db
      .select({ label: revisions.label })
      .from(revisions)
      .where(eq(revisions.chat_id, chat.id))
      .orderBy(desc(revisions.created_at), desc(revisions.id))
      .limit(1);
    out.push({
      ...(await chatJson(ctx, chat, false)),
      permission: sh.permission,
      owner_name: owner.name,
      owner_email: owner.email,
      current: last?.label ?? null,
    });
  }
  return { chats: out };
}

export async function shared(ctx: Ctx, user: User, chatId: string) {
  const [c, perm] = await chatAccess(ctx, user, chatId);
  const [owner] = await ctx.db.select({ name: users.name }).from(users).where(eq(users.id, c.user_id));
  return { ...(await chatJson(ctx, c)), permission: perm, owner_name: owner?.name ?? "" };
}

/** Copies one revision (the latest, or [revision]) into a new chat owned by [user], with its own file. */
export async function fork(ctx: Ctx, user: User, chatId: string, revision: string | null | undefined, ip = "") {
  const [c] = await chatAccess(ctx, user, chatId);
  const revs = await ctx.db.select().from(revisions).where(eq(revisions.chat_id, c.id)).orderBy(asc(revisions.created_at), asc(revisions.id));
  const rev = revision ? revs.find((r) => r.label === revision) : revs.at(-1);
  if (!rev) throw new HttpError(422, revs.length ? "That revision wasn't found." : "There is no screen to fork yet.");
  let styleId = c.style_id;
  if (styleId) {
    const [st] = await ctx.db.select().from(styles).where(eq(styles.id, styleId));
    if (!st || st.deleted_at || (st.owner_id !== user.id && st.visibility !== "everyone")) styleId = null;
  }
  const [owner] = await ctx.db.select({ name: users.name }).from(users).where(eq(users.id, c.user_id));
  const [created] = await ctx.db
    .insert(chats)
    .values({ user_id: user.id, style_id: styleId, title: `${c.title} (copy)`.slice(0, 200), input_kind: c.input_kind })
    .returning();
  const file = htmlFiles.save(ctx.settings, created, htmlFiles.read(rev)); // the fork gets its own file, under the new owner
  await ctx.db.insert(revisions).values({
    ...file,
    chat_id: created.id,
    label: "A",
    note: `Forked from ${owner?.name || "a colleague"}'s revision ${rev.label}`,
    model: rev.model,
    seconds: rev.seconds,
    created_by: user.id,
  });
  await ctx.db.insert(messages).values({
    chat_id: created.id,
    sender: "ai",
    text: `Copied from “${c.title}”, revision ${rev.label}. Ask for changes to make it yours.`,
    revision_id: "A",
  });
  await log(ctx, user.id, "chat.fork", "chat", c.id, { after: { new_chat: created.id, revision: rev.label }, ip });
  return chatJson(ctx, created);
}
