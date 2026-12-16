import { authenticate, json } from "@/server/http";
import { route } from "@/server/http/route";
import { usageFor } from "@/server/limits";

export const GET = route(async (ctx, req) => json(await usageFor(ctx, await authenticate(ctx, req))));
