import { getApp } from "../app";
import type { Ctx } from "../context";
import { errorResponse } from "./index";

type Params = Record<string, string>;

/**
 * Wraps a handler for an app/api route file: gives it the server context and the
 * route params, and turns thrown errors into the API's { detail } JSON.
 */
export function route<P extends Params = Params>(fn: (ctx: Ctx, req: Request, params: P) => Promise<Response>) {
  return async (req: Request, info?: { params?: Promise<P> }): Promise<Response> => {
    // Read the request before anything else (outside the try): this is how Next.js learns
    // never to prerender an API route at build time.
    void req.headers.get("authorization");
    try {
      const ctx = await getApp();
      const params = ((await info?.params) ?? {}) as P;
      return await fn(ctx, req, params);
    } catch (err) {
      return errorResponse(err);
    }
  };
}
