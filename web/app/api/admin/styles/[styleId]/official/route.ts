import { authenticateAdmin, caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { OfficialIn } from "@/server/collab/schemas";
import * as styles from "@/server/collab/styles";

export const PUT = route<{ styleId: string }>(async (ctx, req, { styleId }) => {
  const admin = await authenticateAdmin(ctx, req);
  const { official } = await readJson(req, OfficialIn);
  return json(await styles.setOfficial(ctx, admin, styleId, official, caller(req).ip));
});
