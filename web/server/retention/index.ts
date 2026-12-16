import { rm } from "node:fs/promises";
import { inArray, lt, or } from "drizzle-orm";
import type { Ctx } from "../context";
import { attachments, messages } from "../db/schema";

/** Deletes prompts, answers and uploads older than [days]. Returns how many rows went. */
export async function purgeOld(ctx: Ctx, days: number, now = ctx.now()): Promise<number> {
  const cutoff = new Date(now.getTime() - days * 86_400_000);
  const oldMessages = ctx.db.select({ id: messages.id }).from(messages).where(lt(messages.created_at, cutoff));
  const oldIds = (await oldMessages).map((m) => m.id);
  const stale = or(lt(attachments.created_at, cutoff), oldIds.length ? inArray(attachments.message_id, oldIds) : undefined);
  const files = await ctx.db.select({ id: attachments.id, path: attachments.storage_path, created_at: attachments.created_at }).from(attachments).where(stale);
  if (files.length) await ctx.db.delete(attachments).where(inArray(attachments.id, files.map((f) => f.id)));
  for (const f of files) if (f.path) await rm(f.path, { force: true });
  if (oldIds.length) await ctx.db.delete(messages).where(inArray(messages.id, oldIds));
  return files.filter((f) => f.created_at < cutoff).length + oldIds.length;
}
