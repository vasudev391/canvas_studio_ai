import { authenticate, json } from "@/server/http";
import { route } from "@/server/http/route";
import { approveRevision } from "@/server/studio/kit-flow";

/** Kit chats: the owner signs off one screen version. */
export const POST = route<{ revisionId: string }>(async (ctx, req, { revisionId }) => json(await approveRevision(ctx, await authenticate(ctx, req), revisionId)));
