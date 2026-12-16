import { authenticateAdmin, caller, noContent } from "@/server/http";
import { route } from "@/server/http/route";
import * as adminUsers from "@/server/admin/users";

export const POST = route<{ uid: string }>(async (ctx, req, { uid }) => {
  const actor = await authenticateAdmin(ctx, req);
  await adminUsers.resetToday(ctx, actor, uid, caller(req).ip);
  return noContent();
});
