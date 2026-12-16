import { authenticate, caller, noContent } from "@/server/http";
import { route } from "@/server/http/route";
import * as shares from "@/server/collab/shares";

export const DELETE = route<{ shareId: string }>(async (ctx, req, { shareId }) => {
  await shares.unshare(ctx, await authenticate(ctx, req), shareId, caller(req).ip);
  return noContent();
});
