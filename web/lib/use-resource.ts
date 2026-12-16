"use client";

import { useCallback, useEffect, useState } from "react";
import { api, ApiError, errorMessage } from "./api/client";

export type Resource<T> = {
  data: T | undefined;
  error: string | null;
  /** HTTP status of the last failure (401: signed out), or null. */
  status: number | null;
  loading: boolean;
  /** Fetches again; keeps the old data on screen while it loads. */
  reload: () => void;
  /** Changes the data on screen without a fetch (after a call that already answered). */
  set: (update: (old: T | undefined) => T | undefined) => void;
};

/** GETs `path` from the API and keeps the answer, the error and a loading flag. Null path: wait. */
export function useResource<T>(path: string | null): Resource<T> {
  const [state, setState] = useState<{ data?: T; error: string | null; status: number | null; loading: boolean; path: string | null }>({
    error: null,
    status: null,
    loading: path !== null,
    path,
  });
  const [tick, setTick] = useState(0);

  // A new path starts from scratch (state derived during render, not in an effect).
  if (state.path !== path) setState({ error: null, status: null, loading: path !== null, path });

  useEffect(() => {
    if (path === null) return;
    const controller = new AbortController();
    api<T>(path, { signal: controller.signal })
      .then((data) => setState({ data, error: null, status: null, loading: false, path }))
      .catch((e: unknown) => {
        if (controller.signal.aborted) return;
        setState((s) => ({ ...s, error: errorMessage(e), status: e instanceof ApiError ? e.status : null, loading: false }));
      });
    return () => controller.abort();
  }, [path, tick]);

  const reload = useCallback(() => {
    setState((s) => ({ ...s, loading: true }));
    setTick((t) => t + 1);
  }, []);
  const set = useCallback((update: (old: T | undefined) => T | undefined) => setState((s) => ({ ...s, data: update(s.data) })), []);
  return { data: state.data, error: state.error, status: state.status, loading: state.loading, reload, set };
}
