/**
 * The HTTP edge of the server modules, written against web-standard Request and
 * Response only (no Next.js), so the same handlers could run in any Node or edge
 * server later (e.g. a separate API service for mobile).
 */
import { ZodError, type ZodType } from "zod";
import { currentUser, isAdmin } from "../auth/service";
import type { Caller, Ctx } from "../context";
import type { User } from "../db/schema";
import { HttpError } from "../errors";

export const ACCESS_COOKIE = "nj_access";
export const REFRESH_COOKIE = "nj_refresh";
export const CSRF_HEADER = "x-nj-csrf";
/** Holds no secret: it only tells the page proxy that a session may exist, so signed-out visitors go to /login. */
export const SESSION_HINT_COOKIE = "nj_session";
const SAFE_METHODS = new Set(["GET", "HEAD", "OPTIONS"]);

export function json(data: unknown, status = 200, headers: HeadersInit = {}): Response {
  const h = new Headers(headers);
  h.set("Content-Type", "application/json");
  return new Response(status === 204 ? null : JSON.stringify(data), { status, headers: h });
}

export const noContent = (headers: HeadersInit = {}) => new Response(null, { status: 204, headers });

/** "Check email: Invalid email." — the same readable 422 the FastAPI backend sent. */
function readable(err: ZodError): string {
  const first = err.issues[0];
  const field = first?.path.join(".") || "input";
  return `Check ${field}: ${first?.message ?? "invalid value"}.`;
}

export function errorResponse(err: unknown): Response {
  if (err instanceof HttpError) return json({ detail: err.detail }, err.status);
  if (err instanceof ZodError) return json({ detail: readable(err) }, 422);
  console.error(err);
  return json({ detail: "Something went wrong on our side. Try again." }, 500);
}

export async function readJson<T>(req: Request, schema: ZodType<T>): Promise<T> {
  let body: unknown;
  try {
    const text = await req.text();
    body = text ? JSON.parse(text) : {};
  } catch {
    throw new HttpError(422, "Check input: the body isn't valid JSON.");
  }
  return schema.parse(body);
}

/** Like readJson, but an empty body is allowed and gives null. */
export async function readOptionalJson<T>(req: Request, schema: ZodType<T>): Promise<T | null> {
  const text = await req.text();
  if (!text.trim()) return null;
  try {
    return schema.parse(JSON.parse(text));
  } catch (e) {
    if (e instanceof ZodError) throw e;
    throw new HttpError(422, "Check input: the body isn't valid JSON.");
  }
}

export function getCookie(req: Request, name: string): string | undefined {
  const header = req.headers.get("cookie");
  if (!header) return undefined;
  for (const part of header.split(";")) {
    const [k, ...v] = part.trim().split("=");
    if (k === name) return decodeURIComponent(v.join("="));
  }
  return undefined;
}

export function caller(req: Request): Caller {
  const forwarded = req.headers.get("x-forwarded-for")?.split(",")[0]?.trim();
  return { ip: forwarded || req.headers.get("x-real-ip") || "", userAgent: req.headers.get("user-agent") ?? "" };
}

/**
 * The access token from a Bearer header (Flutter, mobile) or the web app's httpOnly
 * cookie. Cookie sign-in on a state-changing request also needs the CSRF header, which
 * a page on another site cannot send.
 */
export function accessTokenOf(req: Request): string {
  const auth = req.headers.get("authorization");
  if (auth?.toLowerCase().startsWith("bearer ")) return auth.slice(7).trim();
  const token = getCookie(req, ACCESS_COOKIE);
  if (!token) throw new HttpError(401, "Please sign in.");
  if (!SAFE_METHODS.has(req.method) && req.headers.get(CSRF_HEADER) !== "1") throw new HttpError(403, "Missing CSRF header.");
  return token;
}

export const authenticate = (ctx: Ctx, req: Request): Promise<User> => currentUser(ctx, accessTokenOf(req));

export async function authenticateAdmin(ctx: Ctx, req: Request): Promise<User> {
  const user = await authenticate(ctx, req);
  if (!isAdmin(user)) throw new HttpError(403, "Only admins can do this.");
  return user;
}

export async function authenticateSuperAdmin(ctx: Ctx, req: Request): Promise<User> {
  const user = await authenticate(ctx, req);
  if (user.role !== "super_admin") throw new HttpError(403, "Only a super admin can do this.");
  return user;
}

// The file is shown as its own document. These headers stop it from acting as this site
// even if someone opens the URL directly: the CSP sandbox gives it an opaque origin (no
// cookies, no same-origin calls back to the API), and the rest stop sniffing, caching on
// shared machines and leaking the URL.
const VIEW_HEADERS = {
  "Content-Security-Policy": "sandbox allow-scripts allow-forms allow-popups allow-modals",
  "X-Content-Type-Options": "nosniff",
  "Cache-Control": "private, no-store",
  "Referrer-Policy": "no-referrer",
  "Cross-Origin-Resource-Policy": "same-origin",
};

// Kit screens and kit files: the page may use only what it carries inline, so nothing reaches
// outside the company network even if the checker missed a way to call out.
const OFFLINE_CSP = "sandbox allow-scripts allow-forms allow-popups allow-modals; default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:";

export const htmlView = (body: Buffer, offline = false) =>
  new Response(new Uint8Array(body), {
    headers: { "Content-Type": "text/html; charset=utf-8", ...VIEW_HEADERS, ...(offline ? { "Content-Security-Policy": OFFLINE_CSP } : {}) },
  });

export const download = (body: Buffer, name: string, type: string) =>
  new Response(new Uint8Array(body), {
    headers: {
      "Content-Type": type,
      "Content-Disposition": `attachment; filename="${name}"`,
      "X-Content-Type-Options": "nosniff",
      "Cache-Control": "private, no-store",
    },
  });

function cookie(name: string, value: string, path: string, maxAge: number, secure: boolean): string {
  return `${name}=${encodeURIComponent(value)}; Path=${path}; Max-Age=${maxAge}; HttpOnly; SameSite=Lax${secure ? "; Secure" : ""}`;
}

/** httpOnly session cookies for the web app: scripts on the page can never read them. */
export function sessionCookies(ctx: Ctx, access: string, refresh: string): Headers {
  const h = new Headers();
  h.append("Set-Cookie", cookie(ACCESS_COOKIE, access, "/api", ctx.settings.ACCESS_MINUTES * 60, ctx.settings.COOKIE_SECURE));
  h.append("Set-Cookie", cookie(REFRESH_COOKIE, refresh, "/api/auth", ctx.settings.REFRESH_DAYS * 86400, ctx.settings.COOKIE_SECURE));
  h.append("Set-Cookie", cookie(SESSION_HINT_COOKIE, "1", "/", ctx.settings.REFRESH_DAYS * 86400, ctx.settings.COOKIE_SECURE));
  return h;
}

export function clearSessionCookies(): Headers {
  const h = new Headers();
  h.append("Set-Cookie", `${ACCESS_COOKIE}=; Path=/api; Max-Age=0; HttpOnly; SameSite=Lax`);
  h.append("Set-Cookie", `${REFRESH_COOKIE}=; Path=/api/auth; Max-Age=0; HttpOnly; SameSite=Lax`);
  h.append("Set-Cookie", `${SESSION_HINT_COOKIE}=; Path=/; Max-Age=0; HttpOnly; SameSite=Lax`);
  return h;
}

/** The URL's query string checked against [schema], with the same readable 422 as a bad body. */
export function readQuery<T>(req: Request, schema: ZodType<T>): T {
  const params = new URL(req.url).searchParams;
  const raw: Record<string, string> = {};
  for (const [k, v] of params) raw[k] = v;
  return schema.parse(raw);
}
