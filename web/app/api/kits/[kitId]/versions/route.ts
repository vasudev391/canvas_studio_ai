import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { KitVersionIn } from "@/server/kits/schemas";
import * as kits from "@/server/kits/service";

export const POST = route<{ kitId: string }>(async (ctx, req, { kitId }) => {
  const user = await authenticate(ctx, req);
  return json(await kits.newVersion(ctx, user, kitId, await readJson(req, KitVersionIn)));
});
