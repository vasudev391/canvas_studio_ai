import { authenticateAdmin, json, readQuery } from "@/server/http";
import { route } from "@/server/http/route";
import { UsersQuery } from "@/server/admin/schemas";
import * as adminUsers from "@/server/admin/users";

export const GET = route(async (ctx, req) => {
  await authenticateAdmin(ctx, req);
  return json(await adminUsers.list(ctx, readQuery(req, UsersQuery)));
});
