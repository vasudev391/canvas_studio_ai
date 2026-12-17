import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { screenPlan } from "@/server/studio/kit-flow";
import { ScreenPlanIn } from "@/server/studio/schemas";

/** Kit chats: approve the analysis plan and get the screen plan (kit widgets per screen). */
export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  return json(await screenPlan(ctx, user, await readJson(req, ScreenPlanIn)));
});
