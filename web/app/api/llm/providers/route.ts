import { authenticate, authenticateAdmin, caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import * as providers from "@/server/llm/providers";

export const GET = route(async (ctx, req) => {
  await authenticate(ctx, req);
  return json(await providers.list(ctx));
});

export const POST = route(async (ctx, req) => {
  const admin = await authenticateAdmin(ctx, req);
  return json(await providers.create(ctx, admin, await readJson(req, providers.ProviderIn), caller(req).ip));
});
