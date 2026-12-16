import { authenticate, caller, download } from "@/server/http";
import { route } from "@/server/http/route";
import { revisionFile } from "@/server/files/access";

export const GET = route<{ revisionId: string }>(async (ctx, req, { revisionId }) => {
  const f = await revisionFile(ctx, await authenticate(ctx, req), revisionId, caller(req).ip);
  return download(f.body, f.name, "text/html; charset=utf-8");
});
