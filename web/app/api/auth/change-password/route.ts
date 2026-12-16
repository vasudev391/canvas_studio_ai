import * as auth from "@/server/auth/service";
import { ChangePasswordIn } from "@/server/auth/schemas";
import { ACCESS_COOKIE, authenticate, caller, getCookie, json, readJson, sessionCookies } from "@/server/http";
import { route } from "@/server/http/route";

export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  const tokens = await auth.changePassword(ctx, user, await readJson(req, ChangePasswordIn), caller(req));
  return json(tokens, 200, getCookie(req, ACCESS_COOKIE) ? sessionCookies(ctx, tokens.access, tokens.refresh) : {});
});
