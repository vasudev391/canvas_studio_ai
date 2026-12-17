import { authenticate, htmlView } from "@/server/http";
import { route } from "@/server/http/route";
import { draftFile } from "@/server/kits/draft";

export const GET = route<{ draftId: string }>(async (ctx, req, { draftId }) => {
  const q = new URL(req.url).searchParams;
  const rel = q.get("path") ?? "";
  const body = draftFile(ctx, await authenticate(ctx, req), draftId, q.get("package") ?? "", rel);
  if (rel.endsWith(".html")) return htmlView(body, true);
  return new Response(new Uint8Array(body), { headers: { "Content-Type": rel.endsWith(".json") ? "application/json" : "text/plain; charset=utf-8", "Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff" } });
});
