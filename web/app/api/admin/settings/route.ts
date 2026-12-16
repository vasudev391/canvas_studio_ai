import { authenticateAdmin, authenticateSuperAdmin, caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import * as config from "@/server/admin/config";
import { SettingsIn } from "@/server/admin/schemas";

export const GET = route(async (ctx, req) => {
  await authenticateAdmin(ctx, req);
  return json(await config.settings(ctx));
});

export const PUT = route(async (ctx, req) => {
  const actor = await authenticateSuperAdmin(ctx, req);
  return json(await config.putSettings(ctx, actor, await readJson(req, SettingsIn), caller(req).ip));
});
