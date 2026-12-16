import { authenticateAdmin, caller, json, noContent, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import * as providers from "@/server/llm/providers";

type P = { pid: string };

export const PATCH = route<P>(async (ctx, req, { pid }) => {
  const admin = await authenticateAdmin(ctx, req);
  return json(await providers.edit(ctx, admin, pid, await readJson(req, providers.ProviderIn), caller(req).ip));
});

export const DELETE = route<P>(async (ctx, req, { pid }) => {
  const admin = await authenticateAdmin(ctx, req);
  await providers.remove(ctx, admin, pid, caller(req).ip);
  return noContent();
});
