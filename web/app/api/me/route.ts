import { authenticate, json } from "@/server/http";
import { route } from "@/server/http/route";
import { userJson } from "@/server/users/json";

export const GET = route(async (ctx, req) => json(userJson(await authenticate(ctx, req))));
