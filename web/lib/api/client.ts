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

/** What a streaming model call reports while it runs. */
export type StreamStage = "thinking" | "writing" | "continuing" | "repairing";
export interface StreamHandlers {
  onStatus?: (stage: StreamStage) => void;
  /** The answer so far, thinking left out. */
  onText?: (soFar: string) => void;
}

/**
 * POSTs to a model route and reads its server-sent events: progress and the answer as it
 * is written, then the same JSON the plain call returns. Errors throw ApiError as api() does.
 */
export async function apiStream<T>(path: string, body: unknown, handlers: StreamHandlers = {}, signal?: AbortSignal, fetchImpl: typeof fetch = fetch): Promise<T> {
  const init: RequestInit = { method: "POST", body: JSON.stringify(body), headers: { Accept: "text/event-stream" }, signal };
  let res = await send(path, init, fetchImpl);
  if (res.status === 401 && (await refreshSession(fetchImpl))) res = await send(path, init, fetchImpl);
  if (!(res.headers.get("content-type") ?? "").includes("text/event-stream")) {
    // An error before streaming started, or a server that answers with JSON.
    if (!res.ok) {
      let message = `Request failed (${res.status})`;
      try {
        const b = (await res.json()) as { detail?: unknown };
        if (typeof b.detail === "string") message = b.detail;
      } catch {
        // keep the generic message
      }
      throw new ApiError(res.status, message);
    }
    return (await res.json()) as T;
  }
  const reader = res.body!.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  let text = "";
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    buffer += decoder.decode(value, { stream: true });
    let end: number;
    while ((end = buffer.indexOf("\n\n")) >= 0) {
      const block = buffer.slice(0, end);
      buffer = buffer.slice(end + 2);
      let event = "message";
      let data = "";
      for (const line of block.split("\n")) {
        if (line.startsWith("event:")) event = line.slice(6).trim();
        else if (line.startsWith("data:")) data += line.slice(5).trim();
      }
      if (!data) continue;
      const payload = JSON.parse(data) as Record<string, unknown>;
      if (event === "status") handlers.onStatus?.(payload.stage as StreamStage);
      else if (event === "text") {
        text = typeof payload.text === "string" ? payload.text : text + String(payload.append ?? "");
        handlers.onText?.(text);
      } else if (event === "done") return payload as T;
      else if (event === "error") throw new ApiError(Number(payload.status) || 500, String(payload.detail ?? "Something went wrong. Try again."));
    }
  }
  throw new ApiError(0, "The connection closed before the answer finished. Try again.");
}
