import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import * as chats from "@/server/studio/chats";
import { ChatIn } from "@/server/studio/schemas";

export const GET = route(async (ctx, req) => json(await chats.list(ctx, await authenticate(ctx, req))));

export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  return json(await chats.create(ctx, user, await readJson(req, ChatIn)));
});
