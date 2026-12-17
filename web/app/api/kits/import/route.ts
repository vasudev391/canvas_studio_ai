import { authenticate, caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { KitImportIn } from "@/server/kits/schemas";
import * as kits from "@/server/kits/service";

export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  return json(await kits.importZip(ctx, user, await readJson(req, KitImportIn), caller(req).ip));
});
