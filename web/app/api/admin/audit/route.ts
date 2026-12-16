import { authenticateAdmin, json, readQuery } from "@/server/http";
import { route } from "@/server/http/route";
import * as config from "@/server/admin/config";
import { AuditQuery } from "@/server/admin/schemas";

export const GET = route(async (ctx, req) => {
  await authenticateAdmin(ctx, req);
  return json(await config.auditList(ctx, readQuery(req, AuditQuery)));
});
