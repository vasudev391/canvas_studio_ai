import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import * as comments from "@/server/collab/comments";
import { CommentIn } from "@/server/collab/schemas";

type P = { chatId: string };

export const GET = route<P>(async (ctx, req, { chatId }) => json(await comments.list(ctx, await authenticate(ctx, req), chatId)));

export const POST = route<P>(async (ctx, req, { chatId }) => {
  const user = await authenticate(ctx, req);
  return json(await comments.add(ctx, user, chatId, await readJson(req, CommentIn)));
});
