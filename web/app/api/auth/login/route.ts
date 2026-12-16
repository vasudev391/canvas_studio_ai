import * as auth from "@/server/auth/service";
import { LoginIn } from "@/server/auth/schemas";
import { caller, json, readJson, sessionCookies } from "@/server/http";
import { route } from "@/server/http/route";

export const POST = route(async (ctx, req) => {
  const body = await readJson(req, LoginIn);
  const tokens = await auth.login(ctx, body, caller(req));
  return json(tokens, 200, body.set_cookie ? sessionCookies(ctx, tokens.access, tokens.refresh) : {});
});
