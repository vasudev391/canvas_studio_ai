import { authenticate, caller, json, noContent, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { StylePatch } from "@/server/collab/schemas";
import * as styles from "@/server/collab/styles";

type P = { styleId: string };

export const PATCH = route<P>(async (ctx, req, { styleId }) => {
  const user = await authenticate(ctx, req);
  return json(await styles.edit(ctx, user, styleId, await readJson(req, StylePatch)));
});

export const DELETE = route<P>(async (ctx, req, { styleId }) => {
  await styles.remove(ctx, await authenticate(ctx, req), styleId, caller(req).ip);
  return noContent();
});
