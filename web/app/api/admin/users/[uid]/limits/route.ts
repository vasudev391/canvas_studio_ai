import { authenticateAdmin, caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { LimitsIn } from "@/server/admin/schemas";
import * as adminUsers from "@/server/admin/users";

export const PUT = route<{ uid: string }>(async (ctx, req, { uid }) => {
  const actor = await authenticateAdmin(ctx, req);
  return json(await adminUsers.setLimits(ctx, actor, uid, await readJson(req, LimitsIn), caller(req).ip));
});
