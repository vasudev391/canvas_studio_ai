import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { eventStream, wantsStream } from "@/server/http/stream";
import { generate } from "@/server/studio/generate";
import { GenerateIn } from "@/server/studio/schemas";

/** Sends the answer as it is written when asked for text/event-stream, else JSON at the end. */
export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  const body = await readJson(req, GenerateIn);
  if (wantsStream(req)) return eventStream((live) => generate(ctx, user, body, live), req.signal);
  return json(await generate(ctx, user, body, { signal: req.signal }));
});
