import { authenticate, caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { publishDraft } from "@/server/kits/draft";
import { PublishIn } from "@/server/kits/schemas";

export const POST = route<{ draftId: string }>(async (ctx, req, { draftId }) => {
  const user = await authenticate(ctx, req);
  return json(await publishDraft(ctx, user, draftId, await readJson(req, PublishIn), caller(req).ip));
});
