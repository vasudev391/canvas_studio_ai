import { authenticateAdmin, caller, json } from "@/server/http";
import { route } from "@/server/http/route";
import * as adminUsers from "@/server/admin/users";

export const POST = route<{ uid: string }>(async (ctx, req, { uid }) => {
  const actor = await authenticateAdmin(ctx, req);
  return json(await adminUsers.changeStatus(ctx, actor, uid, "approve", caller(req).ip));
});
