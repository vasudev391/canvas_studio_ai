/** Error thrown for any non-2xx answer from the API, with the API's `detail` when it sends one. */
export class ApiError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
    this.name = "ApiError";
  }
}

const SAFE_METHODS = new Set(["GET", "HEAD", "OPTIONS"]);

async function send(path: string, init: RequestInit, fetchImpl: typeof fetch): Promise<Response> {
  const headers = new Headers(init.headers);
  if (init.body && !(init.body instanceof FormData) && !headers.has("Content-Type")) {
    headers.set("Content-Type", "application/json");
  }
  if (!SAFE_METHODS.has((init.method ?? "GET").toUpperCase())) headers.set("X-NJ-CSRF", "1");
  return fetchImpl(`/api${path}`, { ...init, headers });
}

let refreshing: Promise<boolean> | null = null;

/** One refresh at a time, shared by every call that got a 401 meanwhile. */
function refreshSession(fetchImpl: typeof fetch): Promise<boolean> {
  refreshing ??= send("/auth/refresh", { method: "POST" }, fetchImpl)
    .then((r) => r.ok)
    .catch(() => false)
    .finally(() => {
      refreshing = null;
    });
  return refreshing;
}

/**
 * Calls this app's own API. The session rides in httpOnly cookies (same origin, sent by
 * the browser); state-changing calls add the CSRF header the API asks for with cookie
 * sign-in. When the short-lived access cookie has expired, it refreshes the session once
 * and repeats the call. `path` is the part after /api, e.g. "/health".
 */
export async function api<T>(path: string, init: RequestInit = {}, fetchImpl: typeof fetch = fetch): Promise<T> {
  let res = await send(path, init, fetchImpl);
  if (res.status === 401 && !path.startsWith("/auth/") && (await refreshSession(fetchImpl))) {
    res = await send(path, init, fetchImpl);
  }
  if (!res.ok) {
    let message = `Request failed (${res.status})`;
    try {
      const body = (await res.json()) as { detail?: unknown };
      if (typeof body.detail === "string") message = body.detail;
    } catch {
      // not JSON: keep the generic message
    }
    throw new ApiError(res.status, message);
  }
  if (res.status === 204) return undefined as T;
  return (await res.json()) as T;
}

/** A readable message for anything a call can throw. */
export const errorMessage = (e: unknown) =>
  e instanceof ApiError ? e.message : e instanceof TypeError ? "Can't reach the server. Check your connection and try again." : "Something went wrong. Try again.";
