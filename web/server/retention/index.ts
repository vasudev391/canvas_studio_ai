import { rm } from "node:fs/promises";
import { inArray, lt, or } from "drizzle-orm";
import type { Ctx } from "../context";
import { attachments, messages } from "../db/schema";

/** Deletes prompts, answers and uploads older than [days]. Returns how many rows went. */
export async function purgeOld(ctx: Ctx, days: number, now = ctx.now()): Promise<number> {
  const cutoff = new Date(now.getTime() - days * 86_400_000);
  const oldMessages = ctx.db.select({ id: messages.id }).from(messages).where(lt(messages.created_at, cutoff));
  const files = await ctx.db
    .delete(attachments)
    .where(or(lt(attachments.created_at, cutoff), inArray(attachments.message_id, oldMessages)))
    .returning({ path: attachments.storage_path, created_at: attachments.created_at });
  for (const f of files) if (f.path) await rm(f.path, { force: true });
  const gone = await ctx.db.delete(messages).where(lt(messages.created_at, cutoff)).returning({ id: messages.id });
  return files.filter((f) => f.created_at < cutoff).length + gone.length;
}
