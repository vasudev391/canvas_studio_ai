import { authenticate, json } from "@/server/http";
import { route } from "@/server/http/route";
import * as projects from "@/server/projects";

export const GET = route<{ projectId: string }>(async (ctx, req, { projectId }) =>
  json(await projects.profile(ctx, await authenticate(ctx, req), projectId)),
);
