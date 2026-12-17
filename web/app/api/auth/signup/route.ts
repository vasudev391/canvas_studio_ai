import * as auth from "@/server/auth/service";
import { SignupIn } from "@/server/auth/schemas";
import { caller, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";

export const POST = route(async (ctx, req) => json(await auth.signup(ctx, await readJson(req, SignupIn), caller(req)), 202));

export const GET = route(async (ctx) => json(await auth.signupInfo(ctx)));
