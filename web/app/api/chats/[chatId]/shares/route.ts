import { authenticate, caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { ShareIn } from "@/server/collab/schemas";
import * as shares from "@/server/collab/shares";

type P = { chatId: string };

export const GET = route<P>(async (ctx, req, { chatId }) => json(await shares.list(ctx, await authenticate(ctx, req), chatId)));

export const POST = route<P>(async (ctx, req, { chatId }) => {
  const user = await authenticate(ctx, req);
  return json(await shares.share(ctx, user, chatId, await readJson(req, ShareIn), caller(req).ip));
});
