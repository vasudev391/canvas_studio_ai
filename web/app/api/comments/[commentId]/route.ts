import { authenticate, noContent } from "@/server/http";
import { route } from "@/server/http/route";
import * as comments from "@/server/collab/comments";

export const DELETE = route<{ commentId: string }>(async (ctx, req, { commentId }) => {
  await comments.remove(ctx, await authenticate(ctx, req), commentId);
  return noContent();
});
