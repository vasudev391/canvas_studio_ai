import { authenticate, caller, json, noContent, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { KitPatch } from "@/server/kits/schemas";
import * as kits from "@/server/kits/service";

type P = { kitId: string };
const versionOf = (req: Request) => {
  const v = new URL(req.url).searchParams.get("version");
  return v ? Number(v) : undefined;
};

export const GET = route<P>(async (ctx, req, { kitId }) => json(await kits.get(ctx, await authenticate(ctx, req), kitId, versionOf(req))));

export const PATCH = route<P>(async (ctx, req, { kitId }) => {
  const user = await authenticate(ctx, req);
  return json(await kits.edit(ctx, user, kitId, await readJson(req, KitPatch)));
});

export const DELETE = route<P>(async (ctx, req, { kitId }) => {
  await kits.remove(ctx, await authenticate(ctx, req), kitId, caller(req).ip);
  return noContent();
});
