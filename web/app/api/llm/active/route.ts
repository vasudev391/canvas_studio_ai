import { authenticateAdmin, caller, noContent, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import * as providers from "@/server/llm/providers";

export const POST = route(async (ctx, req) => {
  const admin = await authenticateAdmin(ctx, req);
  const { id } = await readJson(req, providers.IdIn);
  await providers.setActive(ctx, admin, id, caller(req).ip);
  return noContent();
});
