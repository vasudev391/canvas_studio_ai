import { authenticateAdmin, caller, json, readQuery } from "@/server/http";
import { route } from "@/server/http/route";
import * as history from "@/server/admin/history";
import { PromptsQuery } from "@/server/admin/schemas";

export const GET = route(async (ctx, req) => {
  const actor = await authenticateAdmin(ctx, req);
  return json(await history.prompts(ctx, actor, readQuery(req, PromptsQuery), caller(req).ip));
});
