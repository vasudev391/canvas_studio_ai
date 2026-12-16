import * as auth from "@/server/auth/service";
import { RefreshIn } from "@/server/auth/schemas";
import { clearSessionCookies, getCookie, noContent, readOptionalJson, REFRESH_COOKIE } from "@/server/http";
import { route } from "@/server/http/route";

export const POST = route(async (ctx, req) => {
  const body = await readOptionalJson(req, RefreshIn);
  const raw = body?.refresh || getCookie(req, REFRESH_COOKIE);
  if (raw) await auth.logout(ctx, raw);
  return noContent(clearSessionCookies());
});
