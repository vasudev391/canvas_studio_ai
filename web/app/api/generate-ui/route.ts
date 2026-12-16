import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { generate } from "@/server/studio/generate";
import { GenerateIn } from "@/server/studio/schemas";

export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  return json(await generate(ctx, user, await readJson(req, GenerateIn)));
});
