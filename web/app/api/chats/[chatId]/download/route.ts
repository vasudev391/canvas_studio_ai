import { authenticate, caller, download } from "@/server/http";
import { route } from "@/server/http/route";
import { chatZip } from "@/server/files/access";

export const GET = route<{ chatId: string }>(async (ctx, req, { chatId }) => {
  const f = await chatZip(ctx, await authenticate(ctx, req), chatId, caller(req).ip);
  return download(f.body, f.name, "application/zip");
});
