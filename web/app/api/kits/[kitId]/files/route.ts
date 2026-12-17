import { authenticate, htmlView } from "@/server/http";
import { route } from "@/server/http/route";
import * as kits from "@/server/kits/service";

const TYPES: Record<string, string> = {
  json: "application/json",
  md: "text/plain; charset=utf-8",
  dart: "text/plain; charset=utf-8",
  png: "image/png",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  webp: "image/webp",
  woff2: "font/woff2",
  woff: "font/woff",
  ttf: "font/ttf",
  otf: "font/otf",
};

/** One file of a kit. HTML is served sandboxed like screen previews. */
export const GET = route<{ kitId: string }>(async (ctx, req, { kitId }) => {
  const q = new URL(req.url).searchParams;
  const rel = q.get("path") ?? "";
  const body = await kits.file(ctx, await authenticate(ctx, req), kitId, rel, q.get("version") ? Number(q.get("version")) : undefined);
  const ext = rel.split(".").pop()?.toLowerCase() ?? "";
  if (ext === "html") return htmlView(body, true);
  return new Response(new Uint8Array(body), {
    headers: { "Content-Type": TYPES[ext] ?? "application/octet-stream", "X-Content-Type-Options": "nosniff", "Cache-Control": "private, no-store" },
  });
});
