import { authenticate, caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { StyleIn } from "@/server/collab/schemas";
import * as styles from "@/server/collab/styles";

export const GET = route(async (ctx, req) => json(await styles.list(ctx, await authenticate(ctx, req))));

export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  return json(await styles.create(ctx, user, await readJson(req, StyleIn), caller(req).ip));
});
