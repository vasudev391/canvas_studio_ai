import { authenticate, json } from "@/server/http";
import { route } from "@/server/http/route";
import { moveToLatest } from "@/server/studio/kit-flow";

/** Kit chats: move to the kit's newest version and re-check every screen. */
export const POST = route<{ chatId: string }>(async (ctx, req, { chatId }) => json(await moveToLatest(ctx, await authenticate(ctx, req), chatId)));
