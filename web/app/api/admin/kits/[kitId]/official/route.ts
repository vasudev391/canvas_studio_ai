import { authenticateAdmin, caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { OfficialIn } from "@/server/collab/schemas";
import * as kits from "@/server/kits/service";

export const PUT = route<{ kitId: string }>(async (ctx, req, { kitId }) => {
  const admin = await authenticateAdmin(ctx, req);
  const { official } = await readJson(req, OfficialIn);
  return json(await kits.setOfficial(ctx, admin, kitId, official, caller(req).ip));
});
