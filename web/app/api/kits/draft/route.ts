import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { startDraft } from "@/server/kits/draft";
import { DraftIn } from "@/server/kits/schemas";

/** Stage 0: send the monorepo's Dart files and pubspecs; the model drafts kits in the background. */
export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  return json(await startDraft(ctx, user, await readJson(req, DraftIn)));
});
