import { authenticate, download } from "@/server/http";
import { route } from "@/server/http/route";
import * as kits from "@/server/kits/service";

export const GET = route<{ kitId: string }>(async (ctx, req, { kitId }) => {
  const v = new URL(req.url).searchParams.get("version");
  const { name, body } = await kits.exportZip(ctx, await authenticate(ctx, req), kitId, v ? Number(v) : undefined);
  return download(body, name, "application/zip");
});
