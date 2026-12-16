import * as auth from "@/server/auth/service";
import { RefreshIn } from "@/server/auth/schemas";
import { HttpError } from "@/server/errors";
import { getCookie, json, readOptionalJson, REFRESH_COOKIE, sessionCookies } from "@/server/http";
import { route } from "@/server/http/route";

export const POST = route(async (ctx, req) => {
  const body = await readOptionalJson(req, RefreshIn);
  const fromCookie = getCookie(req, REFRESH_COOKIE);
  const raw = body?.refresh || fromCookie;
  if (!raw) throw new HttpError(401, "Your session has expired. Please sign in again.");
  const tokens = await auth.refresh(ctx, raw);
  return json(tokens, 200, fromCookie ? sessionCookies(ctx, tokens.access, tokens.refresh) : {});
});
