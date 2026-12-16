import { authenticate, json } from "@/server/http";
import { route } from "@/server/http/route";
import * as shares from "@/server/collab/shares";

export const GET = route(async (ctx, req) => json(await shares.sharedWithMe(ctx, await authenticate(ctx, req))));
