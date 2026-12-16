import { authenticate, json } from "@/server/http";
import { route } from "@/server/http/route";
import * as shares from "@/server/collab/shares";

export const GET = route<{ chatId: string }>(async (ctx, req, { chatId }) => json(await shares.shared(ctx, await authenticate(ctx, req), chatId)));
