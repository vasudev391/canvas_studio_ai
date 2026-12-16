import { json } from "@/server/http";
import { route } from "@/server/http/route";

export const GET = route(async () => json({ ok: true }));
