/** Admin: what a user (or everyone) made. Reading someone's history is audited. */
import { and, count, desc, eq, gt, gte, isNull, lt, notExists, or, type SQL } from "drizzle-orm";
import { alias } from "drizzle-orm/mysql-core";
import { log } from "../audit";
import type { Ctx } from "../context";
import { attachments, chats, loginEvents, messages, projects, revisions, users, type User } from "../db/schema";
import * as htmlFiles from "../files/html";
import { attachmentJson, chatJson, fileUrls, projectJson } from "../studio/json";
import { iso } from "../users/json";
import { DAY, parseDate, target } from "./common";
import { containsText } from "../db/dialect";

type Page = { page: number; size: number };
const window = (p: Page) => ({ offset: (p.page - 1) * p.size, limit: p.size });

const viewed = (ctx: Ctx, actor: User, uid: string, tab: string, ip: string) =>
  log(ctx, actor.id, "user.view_history", "user", uid, { after: { tab }, ip });

export async function userChats(ctx: Ctx, actor: User, uid: string, p: Page, ip = "") {
  await target(ctx, uid);
  const [{ n }] = await ctx.db.select({ n: count() }).from(chats).where(eq(chats.user_id, uid));
  const { offset, limit } = window(p);
  const rows = await ctx.db.select().from(chats).where(eq(chats.user_id, uid)).orderBy(desc(chats.updated_at)).offset(offset).limit(limit);
  await viewed(ctx, actor, uid, "chats", ip);
  return { items: await Promise.all(rows.map(async (c) => ({ ...(await chatJson(ctx, c)), deleted: c.deleted_at !== null }))), total: Number(n) };
}

/** The latest revision of every chat (of one user, or of everyone), newest first. */
async function designs(ctx: Ctx, uid: string | null, p: Page) {
  // A revision is a chat's latest when no later one exists for the same chat.
  const later = alias(revisions, "later");
  const newer = ctx.db
    .select({ id: later.id })
    .from(later)
    .where(and(eq(later.chat_id, revisions.chat_id), or(gt(later.created_at, revisions.created_at), and(eq(later.created_at, revisions.created_at), gt(later.id, revisions.id)))));
  const where = and(notExists(newer), uid ? eq(chats.user_id, uid) : undefined);
  const [{ n }] = await ctx.db
    .select({ n: count() })
    .from(revisions)
    .innerJoin(chats, eq(chats.id, revisions.chat_id))
    .where(where);
  const { offset, limit } = window(p);
  const rows = await ctx.db
    .select({ rev: revisions, chat: chats, user: users })
    .from(revisions)
    .innerJoin(chats, eq(chats.id, revisions.chat_id))
    .innerJoin(users, eq(users.id, chats.user_id))
    .where(where)
    .orderBy(desc(revisions.created_at))
    .offset(offset)
    .limit(limit);
  const items = rows.map(({ rev, chat, user }) => ({
    chat_id: chat.id,
    chat_title: chat.title,
    user_id: user.id,
    user_email: user.email,
    user_name: user.name,
    label: rev.label,
    html: htmlFiles.read(rev),
    model: rev.model,
    created_at: iso(rev.created_at),
    ...fileUrls(rev),
  }));
  return { items, total: Number(n) };
}

export async function userDesigns(ctx: Ctx, actor: User, uid: string, p: Page, ip = "") {
  await target(ctx, uid);
  const out = await designs(ctx, uid, p);
  await viewed(ctx, actor, uid, "designs", ip);
  return out;
}

export async function allDesigns(ctx: Ctx, actor: User, p: Page, ip = "") {
  const out = await designs(ctx, null, p);
  await log(ctx, actor.id, "designs.view", "designs", "", { ip });
  return out;
}

export async function userProjects(ctx: Ctx, actor: User, uid: string, ip = "") {
  await target(ctx, uid);
  const rows = await ctx.db.select().from(projects).where(eq(projects.owner_id, uid)).orderBy(desc(projects.created_at));
  await viewed(ctx, actor, uid, "projects", ip);
  return { items: rows.map((r) => projectJson(r)), total: rows.length };
}

export async function userUploads(ctx: Ctx, actor: User, uid: string, p: Page, ip = "") {
  await target(ctx, uid);
  const [{ n }] = await ctx.db.select({ n: count() }).from(attachments).where(eq(attachments.user_id, uid));
  const { offset, limit } = window(p);
  const rows = await ctx.db.select().from(attachments).where(eq(attachments.user_id, uid)).orderBy(desc(attachments.created_at)).offset(offset).limit(limit);
  await viewed(ctx, actor, uid, "uploads", ip);
  return { items: rows.map((a) => ({ ...attachmentJson(a), created_at: iso(a.created_at) })), total: Number(n) };
}

export async function userLogins(ctx: Ctx, uid: string, p: Page) {
  await target(ctx, uid);
  const [{ n }] = await ctx.db.select({ n: count() }).from(loginEvents).where(eq(loginEvents.user_id, uid));
  const { offset, limit } = window(p);
  const rows = await ctx.db.select().from(loginEvents).where(eq(loginEvents.user_id, uid)).orderBy(desc(loginEvents.created_at)).offset(offset).limit(limit);
  return {
    items: rows.map((e) => ({ success: e.success, reason: e.reason, ip: e.ip, user_agent: e.user_agent, created_at: iso(e.created_at) })),
    total: Number(n),
  };
}

export async function prompts(ctx: Ctx, actor: User, f: Page & { q?: string; user?: string; from?: string; to?: string }, ip = "") {
  const where: SQL[] = [eq(messages.sender, "user")];
  if (f.q?.trim()) where.push(containsText(messages.text, f.q.trim()));
  if (f.user) where.push(eq(chats.user_id, f.user));
  const start = parseDate(f.from, ctx.settings.TIMEZONE);
  if (start) where.push(gte(messages.created_at, start));
  const end = parseDate(f.to, ctx.settings.TIMEZONE);
  if (end) where.push(lt(messages.created_at, new Date(end.getTime() + DAY)));
  const [{ n }] = await ctx.db.select({ n: count() }).from(messages).innerJoin(chats, eq(chats.id, messages.chat_id)).where(and(...where));
  const { offset, limit } = window(f);
  const rows = await ctx.db
    .select({ m: messages, c: chats, u: users })
    .from(messages)
    .innerJoin(chats, eq(chats.id, messages.chat_id))
    .innerJoin(users, eq(users.id, chats.user_id))
    .where(and(...where))
    .orderBy(desc(messages.created_at))
    .offset(offset)
    .limit(limit);
  await log(ctx, actor.id, "prompts.view", "prompts", "", { after: { q: f.q ?? null, user: f.user ?? null }, ip });
  return {
    items: rows.map(({ m, c, u }) => ({
      id: m.id,
      text: m.text,
      created_at: iso(m.created_at),
      chat_id: c.id,
      chat_title: c.title,
      user_id: u.id,
      user_email: u.email,
      user_name: u.name,
    })),
    total: Number(n),
  };
}

export async function allProjects(ctx: Ctx, p: Page) {
  const [{ n }] = await ctx.db.select({ n: count() }).from(projects).where(isNull(projects.deleted_at));
  const { offset, limit } = window(p);
  const rows = await ctx.db
    .select({ p: projects, u: users })
    .from(projects)
    .innerJoin(users, eq(users.id, projects.owner_id))
    .where(isNull(projects.deleted_at))
    .orderBy(desc(projects.created_at))
    .offset(offset)
    .limit(limit);
  const counts = new Map(
    (await ctx.db.select({ id: chats.project_id, n: count(chats.id) }).from(chats).groupBy(chats.project_id)).map((r) => [r.id, Number(r.n)]),
  );
  return { items: rows.map(({ p, u }) => ({ ...projectJson(p, counts.get(p.id) ?? 0), owner_email: u.email, owner_name: u.name })), total: Number(n) };
}
