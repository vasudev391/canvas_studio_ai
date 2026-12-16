import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { analyze } from "@/server/studio/generate";
import { AnalyzeIn } from "@/server/studio/schemas";

export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  return json(await analyze(ctx, user, await readJson(req, AnalyzeIn)));
});
