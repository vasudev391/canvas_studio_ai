import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { approveScreenPlan } from "@/server/studio/kit-flow";
import { ScreenPlanApproveIn } from "@/server/studio/schemas";

export const POST = route<{ messageId: string }>(async (ctx, req, { messageId }) => {
  const user = await authenticate(ctx, req);
  return json(await approveScreenPlan(ctx, user, messageId, await readJson(req, ScreenPlanApproveIn)));
});
