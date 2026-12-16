import type { Ctx } from "../context";
import { auditLogs } from "../db/schema";

/** Adds an audit row. */
export async function log(
  ctx: Ctx,
  actorId: string | null,
  action: string,
  targetType = "",
  targetId = "",
  extra: { before?: Record<string, unknown> | null; after?: Record<string, unknown> | null; ip?: string } = {},
): Promise<void> {
  await ctx.db.insert(auditLogs).values({
    actor_id: actorId,
    action,
    target_type: targetType,
    target_id: targetId ?? "",
    before_json: extra.before ?? null,
    after_json: extra.after ?? null,
    ip: (extra.ip ?? "").slice(0, 64),
    created_at: ctx.now(),
  });
}
