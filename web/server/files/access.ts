/**
 * Guarded access to generated HTML files. Who can read a revision's file: the chat's
 * owner, people it is shared with (any permission), and admins (each read is audited).
 * Anyone else gets 404, so ids can't be probed.
 */
import { asc, eq } from "drizzle-orm";
import JSZip from "jszip";
import * as audit from "../audit";
import { isAdmin } from "../auth/service";
import { chatAccess } from "../collab/access";
import type { Ctx } from "../context";
import { chats, revisions, type Chat, type Revision, type User } from "../db/schema";
import { HttpError } from "../errors";
import * as htmlFiles from "./html";

const REV_404 = "That screen wasn't found.";

const slug = (text: string) =>
  text
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 60) || "screen";

async function chatForReader(ctx: Ctx, user: User, chatId: string, ip: string): Promise<Chat> {
  try {
    return (await chatAccess(ctx, user, chatId))[0];
  } catch (e) {
    if (!isAdmin(user)) throw e;
  }
  const [chat] = await ctx.db.select().from(chats).where(eq(chats.id, chatId));
  if (!chat || chat.deleted_at) throw new HttpError(404, REV_404);
  await audit.log(ctx, user.id, "file.admin_read", "chat", chat.id, { ip });
  return chat;
}

async function readable(ctx: Ctx, user: User, revisionId: string, ip: string): Promise<[Revision, Chat]> {
  const [rev] = await ctx.db.select().from(revisions).where(eq(revisions.id, revisionId));
  if (!rev) throw new HttpError(404, REV_404);
  try {
    return [rev, await chatForReader(ctx, user, rev.chat_id, ip)];
  } catch {
    throw new HttpError(404, REV_404);
  }
}

function bytesOf(rev: Revision): Buffer {
  const b = htmlFiles.bytes(rev);
  if (!b) throw new HttpError(404, REV_404);
  return b;
}

export interface FileOut {
  body: Buffer;
  name: string;
  /** A kit chat's screen: served with no network at all. */
  offline?: boolean;
}

export async function revisionFile(ctx: Ctx, user: User, revisionId: string, ip = ""): Promise<FileOut> {
  const [rev, chat] = await readable(ctx, user, revisionId, ip);
  return { body: bytesOf(rev), name: `${slug(chat.title)}-${rev.label}.html`, offline: Boolean(chat.kit_id) };
}

/** Every revision of a chat as one .zip: <chat>-A.html, <chat>-B.html, ... */
export async function chatZip(ctx: Ctx, user: User, chatId: string, ip = ""): Promise<FileOut> {
  let chat: Chat;
  try {
    chat = await chatForReader(ctx, user, chatId, ip);
  } catch {
    throw new HttpError(404, "That chat wasn't found.");
  }
  const revs = await ctx.db.select().from(revisions).where(eq(revisions.chat_id, chat.id)).orderBy(asc(revisions.created_at), asc(revisions.id));
  if (!revs.length) throw new HttpError(404, "This chat has no screens yet.");
  const name = slug(chat.title);
  const zip = new JSZip();
  if (chat.kit_id) {
    // Kit chats: only the signed-off version of each screen, named by screen.
    const approved = revs.filter((r) => r.approved_at && r.screen);
    if (!approved.length) throw new HttpError(404, "No screen is approved yet.");
    for (const r of approved) {
      const b = htmlFiles.bytes(r);
      if (b) zip.file(`${r.screen!.replace(/[\\/:*?"<>|]+/g, "-").slice(0, 80)}.html`, b);
    }
    return { body: await zip.generateAsync({ type: "nodebuffer", compression: "DEFLATE" }), name: `${name}.zip` };
  }
  for (const r of revs) {
    const b = htmlFiles.bytes(r);
    if (b) zip.file(`${name}-${r.label}.html`, b); // a file that has gone is left out, not a failed download
  }
  return { body: await zip.generateAsync({ type: "nodebuffer", compression: "DEFLATE" }), name: `${name}.zip` };
}
