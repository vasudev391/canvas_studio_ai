import { authenticate, caller, json, readOptionalJson } from "@/server/http";
import { route } from "@/server/http/route";
import { ForkIn } from "@/server/collab/schemas";
import * as shares from "@/server/collab/shares";

export const POST = route<{ chatId: string }>(async (ctx, req, { chatId }) => {
  const user = await authenticate(ctx, req);
  const body = await readOptionalJson(req, ForkIn);
  return json(await shares.fork(ctx, user, chatId, body?.revision, caller(req).ip));
});
