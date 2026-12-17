import { authenticate, json } from "@/server/http";
import { route } from "@/server/http/route";
import * as kits from "@/server/kits/service";

export const GET = route(async (ctx, req) => json(await kits.list(ctx, await authenticate(ctx, req))));
