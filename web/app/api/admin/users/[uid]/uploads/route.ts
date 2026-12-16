import { authenticateAdmin, caller, json, readQuery } from "@/server/http";
import { route } from "@/server/http/route";
import * as history from "@/server/admin/history";
import { pageQuery } from "@/server/admin/schemas";

const Query = pageQuery(50);

export const GET = route<{ uid: string }>(async (ctx, req, { uid }) => {
  const actor = await authenticateAdmin(ctx, req);
  return json(await history.userUploads(ctx, actor, uid, readQuery(req, Query), caller(req).ip));
});
