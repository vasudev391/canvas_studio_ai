/**
 * Server-sent events for the model calls. A client that sends `Accept: text/event-stream`
 * gets the answer as it is written; any other client gets the usual JSON at the end.
 *
 * Events: `status` { stage }, `text` { append } or { text } (the answer so far), then
 * `done` with the same JSON the plain call returns, or `error` { status, detail }.
 */
import type { Live } from "../studio/generate";
import { errorResponse } from "./index";

export const wantsStream = (req: Request) => (req.headers.get("accept") ?? "").includes("text/event-stream");

export function eventStream(run: (live: Live) => Promise<unknown>, requestSignal?: AbortSignal): Response {
  const encoder = new TextEncoder();
  const stop = new AbortController();
  const signal = requestSignal ? AbortSignal.any([stop.signal, requestSignal]) : stop.signal;
  let closed = false;
  let heartbeat: ReturnType<typeof setInterval> | undefined;

  const body = new ReadableStream<Uint8Array>({
    async start(controller) {
      const send = (event: string, data: unknown) => {
        if (closed) return;
        try {
          controller.enqueue(encoder.encode(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`));
        } catch {
          closed = true;
        }
      };
      // A comment every 15 s keeps proxies from closing a quiet connection while the model thinks.
      heartbeat = setInterval(() => {
        if (closed) return;
        try {
          controller.enqueue(encoder.encode(": keep-alive\n\n"));
        } catch {
          closed = true;
        }
      }, 15_000);
      let sent = "";
      const live: Live = {
        signal,
        status: (stage) => send("status", { stage }),
        text: (soFar) => {
          // Only the new part when the answer grew; the whole text when it changed (a repair).
          if (soFar.startsWith(sent)) {
            if (soFar.length > sent.length) send("text", { append: soFar.slice(sent.length) });
          } else send("text", { text: soFar });
          sent = soFar;
        },
      };
      try {
        send("done", await run(live));
      } catch (err) {
        const res = errorResponse(err);
        const { detail } = (await res.json()) as { detail: string };
        send("error", { status: res.status, detail });
      } finally {
        clearInterval(heartbeat);
        if (!closed) {
          closed = true;
          controller.close();
        }
      }
    },
    cancel() {
      // The browser went away: stop the model call too.
      closed = true;
      clearInterval(heartbeat);
      stop.abort();
    },
  });
  return new Response(body, {
    headers: { "Content-Type": "text/event-stream; charset=utf-8", "Cache-Control": "no-cache, no-transform", "X-Accel-Buffering": "no" },
  });
}
