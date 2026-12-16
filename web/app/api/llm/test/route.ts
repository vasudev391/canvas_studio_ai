import { authenticateAdmin, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import * as providers from "@/server/llm/providers";

export const POST = route(async (ctx, req) => {
  await authenticateAdmin(ctx, req);
  return json(await providers.test(ctx, await readJson(req, providers.ProviderIn)));
});
