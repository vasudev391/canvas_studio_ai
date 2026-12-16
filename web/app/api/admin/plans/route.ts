import { authenticateAdmin, caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import * as config from "@/server/admin/config";
import { PlansIn } from "@/server/admin/schemas";

export const GET = route(async (ctx, req) => {
  await authenticateAdmin(ctx, req);
  return json(await config.plans(ctx));
});

export const PUT = route(async (ctx, req) => {
  const actor = await authenticateAdmin(ctx, req);
  return json(await config.savePlans(ctx, actor, await readJson(req, PlansIn), caller(req).ip));
});
