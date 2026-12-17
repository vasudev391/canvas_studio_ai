import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { eventStream, wantsStream } from "@/server/http/stream";
import { plan } from "@/server/studio/generate";
import { PlanIn } from "@/server/studio/schemas";

/** Sends the answer as it is written when asked for text/event-stream, else JSON at the end. */
export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  const body = await readJson(req, PlanIn);
  if (wantsStream(req)) return eventStream((live) => plan(ctx, user, body, live), req.signal);
  return json(await plan(ctx, user, body, { signal: req.signal }));
});
