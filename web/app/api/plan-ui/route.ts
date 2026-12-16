import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { plan } from "@/server/studio/generate";
import { PlanIn } from "@/server/studio/schemas";

export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  return json(await plan(ctx, user, await readJson(req, PlanIn)));
});
