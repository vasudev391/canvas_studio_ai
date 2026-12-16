import { authenticateAdmin, caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { TopupIn } from "@/server/admin/schemas";
import * as adminUsers from "@/server/admin/users";

export const POST = route<{ uid: string }>(async (ctx, req, { uid }) => {
  const actor = await authenticateAdmin(ctx, req);
  return json(await adminUsers.topup(ctx, actor, uid, await readJson(req, TopupIn), caller(req).ip));
});
