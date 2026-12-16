import { authenticate, noContent } from "@/server/http";
import { route } from "@/server/http/route";
import * as projects from "@/server/projects";

export const DELETE = route<{ projectId: string }>(async (ctx, req, { projectId }) => {
  await projects.remove(ctx, await authenticate(ctx, req), projectId);
  return noContent();
});
