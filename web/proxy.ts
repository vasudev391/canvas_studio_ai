import { NextResponse, type NextRequest } from "next/server";

/**
 * Sends signed-out visitors to /login before a studio page renders.
 * This is only a convenience: the session cookies are scoped to /api, so the page can't
 * see them, and every API route checks the session itself. The proxy only looks for the
 * secret-free nj_session hint that sign-in sets next to them.
 */
export function proxy(request: NextRequest) {
  if (request.cookies.has("nj_session")) return NextResponse.next();
  const login = new URL("/login", request.url);
  const next = request.nextUrl.pathname + request.nextUrl.search;
  if (next !== "/") login.searchParams.set("next", next);
  return NextResponse.redirect(login);
}

export const config = {
  // Every page except sign-in, sign-up, the API and static files.
  matcher: ["/((?!api|login|signup|_next/static|_next/image|favicon.ico|.*\\.(?:png|svg|jpg|ico|txt)$).*)"],
};
