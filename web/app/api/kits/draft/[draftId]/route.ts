import { authenticate, json } from "@/server/http";
import { route } from "@/server/http/route";
import { getDraft } from "@/server/kits/draft";

export const GET = route<{ draftId: string }>(async (ctx, req, { draftId }) => json(getDraft(ctx, await authenticate(ctx, req), draftId)));
