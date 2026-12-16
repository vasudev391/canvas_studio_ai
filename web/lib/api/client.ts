/** Error thrown for any non-2xx answer from the API, with FastAPI's `detail` when it sends one. */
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

/**
 * Calls FastAPI through this app's own /api rewrite, so the browser never needs CORS.
 * The session rides in FastAPI's httpOnly cookie (same origin, sent by the browser);
 * state-changing calls add the CSRF header FastAPI asks for with cookie sign-in.
 * `path` is the part after /api, e.g. "/health".
 */
export async function api<T>(path: string, init: RequestInit = {}, fetchImpl: typeof fetch = fetch): Promise<T> {
  const headers = new Headers(init.headers);
  if (init.body && !(init.body instanceof FormData) && !headers.has("Content-Type")) {
    headers.set("Content-Type", "application/json");
  }
  if (!SAFE_METHODS.has((init.method ?? "GET").toUpperCase())) headers.set("X-NJ-CSRF", "1");
  const res = await fetchImpl(`/api${path}`, { ...init, headers });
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
