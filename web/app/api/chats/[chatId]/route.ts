import { authenticate, json, noContent, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import * as chats from "@/server/studio/chats";
import { ChatPatch } from "@/server/studio/schemas";

type P = { chatId: string };

export const GET = route<P>(async (ctx, req, { chatId }) => json(await chats.get(ctx, await authenticate(ctx, req), chatId)));

export const PATCH = route<P>(async (ctx, req, { chatId }) => {
  const user = await authenticate(ctx, req);
  await chats.patch(ctx, user, chatId, await readJson(req, ChatPatch));
  return noContent();
});

export const DELETE = route<P>(async (ctx, req, { chatId }) => {
  await chats.remove(ctx, await authenticate(ctx, req), chatId);
  return noContent();
});
