import { authenticateAdmin, caller, json } from "@/server/http";
import { route } from "@/server/http/route";
import * as history from "@/server/admin/history";

export const GET = route<{ uid: string }>(async (ctx, req, { uid }) => {
  const actor = await authenticateAdmin(ctx, req);
  return json(await history.userProjects(ctx, actor, uid, caller(req).ip));
});
