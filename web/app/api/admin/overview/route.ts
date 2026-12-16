import { authenticateAdmin, json, readQuery } from "@/server/http";
import { route } from "@/server/http/route";
import { overview } from "@/server/admin/overview";
import { OverviewQuery } from "@/server/admin/schemas";

export const GET = route(async (ctx, req) => {
  await authenticateAdmin(ctx, req);
  return json(await overview(ctx, readQuery(req, OverviewQuery).days));
});
