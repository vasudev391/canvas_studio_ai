/** Background work the FastAPI backend ran from cron: send queued email, remove old prompts and uploads. */
import * as appSettings from "../app-settings";
import type { Ctx } from "../context";
import { sendPending } from "../email";
import { purgeOld } from "../retention";

export async function runJobs(ctx: Ctx): Promise<{ sent: number; removed: number }> {
  const sent = await sendPending(ctx);
  const days = Number(await appSettings.get(ctx, "retention_days")) || 180;
  const removed = await purgeOld(ctx, days);
  return { sent, removed };
}
