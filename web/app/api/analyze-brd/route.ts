import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { eventStream, wantsStream } from "@/server/http/stream";
import { analyze } from "@/server/studio/generate";
import { AnalyzeIn } from "@/server/studio/schemas";

/** Sends the answer as it is written when asked for text/event-stream, else JSON at the end. */
export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  const body = await readJson(req, AnalyzeIn);
  if (wantsStream(req)) return eventStream((live) => analyze(ctx, user, body, live), req.signal);
  return json(await analyze(ctx, user, body, { signal: req.signal }));
});
