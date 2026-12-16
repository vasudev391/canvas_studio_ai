import { authenticateAdmin, json, readQuery } from "@/server/http";
import { route } from "@/server/http/route";
import * as history from "@/server/admin/history";
import { pageQuery } from "@/server/admin/schemas";

const Query = pageQuery();

export const GET = route(async (ctx, req) => {
  await authenticateAdmin(ctx, req);
  return json(await history.allProjects(ctx, readQuery(req, Query)));
});
