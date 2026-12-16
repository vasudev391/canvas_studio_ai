import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import * as projects from "@/server/projects";
import { ProjectIn } from "@/server/studio/schemas";

export const GET = route(async (ctx, req) => json(await projects.list(ctx, await authenticate(ctx, req))));

export const POST = route(async (ctx, req) => {
  const user = await authenticate(ctx, req);
  return json(await projects.create(ctx, user, await readJson(req, ProjectIn)));
});
