import { authenticateAdmin, caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { UserPatch } from "@/server/admin/schemas";
import * as adminUsers from "@/server/admin/users";

type P = { uid: string };

export const GET = route<P>(async (ctx, req, { uid }) => {
  await authenticateAdmin(ctx, req);
  return json(await adminUsers.detail(ctx, uid));
});

export const PATCH = route<P>(async (ctx, req, { uid }) => {
  const actor = await authenticateAdmin(ctx, req);
  return json(await adminUsers.edit(ctx, actor, uid, await readJson(req, UserPatch), caller(req).ip));
});
