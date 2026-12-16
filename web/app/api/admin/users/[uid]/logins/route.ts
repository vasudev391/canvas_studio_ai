import { authenticateAdmin, json, readQuery } from "@/server/http";
import { route } from "@/server/http/route";
import * as history from "@/server/admin/history";
import { pageQuery } from "@/server/admin/schemas";

const Query = pageQuery();

export const GET = route<{ uid: string }>(async (ctx, req, { uid }) => {
  await authenticateAdmin(ctx, req);
  return json(await history.userLogins(ctx, uid, readQuery(req, Query)));
});
