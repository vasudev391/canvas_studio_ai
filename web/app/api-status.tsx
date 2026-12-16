"use client";

import { useEffect, useState } from "react";
import { api } from "@/lib/api/client";

type State = { kind: "loading" } | { kind: "ok" } | { kind: "error"; message: string };

/** Shows whether the FastAPI backend answers through the /api rewrite. */
export function ApiStatus() {
  const [state, setState] = useState<State>({ kind: "loading" });

  useEffect(() => {
    const controller = new AbortController();
    api("/health", { signal: controller.signal })
      .then(() => setState({ kind: "ok" }))
      .catch((e: unknown) => {
        if (controller.signal.aborted) return;
        setState({ kind: "error", message: e instanceof Error ? e.message : "Unknown error" });
      });
    return () => controller.abort();
  }, []);

  return (
    <p role="status" className="rounded-md border border-line bg-bg2 px-4 py-3 text-sm">
      {state.kind === "loading" && <span className="text-text3">Checking the backend…</span>}
      {state.kind === "ok" && <span className="text-success">Backend reachable at /api.</span>}
      {state.kind === "error" && (
        <span className="text-warning">
          Backend not reachable ({state.message}). Start FastAPI on port 8000 or set API_ORIGIN.
        </span>
      )}
    </p>
  );
}
