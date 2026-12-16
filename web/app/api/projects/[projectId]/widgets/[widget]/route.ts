import { authenticate, noContent, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import * as projects from "@/server/projects";
import { WidgetPatch } from "@/server/studio/schemas";

export const PATCH = route<{ projectId: string; widget: string }>(async (ctx, req, { projectId, widget }) => {
  const user = await authenticate(ctx, req);
  const { reuse } = await readJson(req, WidgetPatch);
  await projects.setReuse(ctx, user, projectId, widget, reuse);
  return noContent();
});
