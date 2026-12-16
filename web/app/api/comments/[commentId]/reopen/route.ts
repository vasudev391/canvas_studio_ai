import { authenticate, json } from "@/server/http";
import { route } from "@/server/http/route";
import * as comments from "@/server/collab/comments";

export const POST = route<{ commentId: string }>(async (ctx, req, { commentId }) =>
  json(await comments.setResolved(ctx, await authenticate(ctx, req), commentId, false)),
);
