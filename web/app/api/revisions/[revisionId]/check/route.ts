import { authenticate, json } from "@/server/http";
import { route } from "@/server/http/route";
import { checkRevision } from "@/server/studio/kit-flow";

/** Kit chats: run the kit checker again on one screen version. */
export const POST = route<{ revisionId: string }>(async (ctx, req, { revisionId }) => json(await checkRevision(ctx, await authenticate(ctx, req), revisionId)));
