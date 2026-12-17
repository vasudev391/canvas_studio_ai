import { authenticate, json, readJson } from "@/server/http";
import { route } from "@/server/http/route";
import { buildScreen } from "@/server/studio/kit-flow";
import { BuildScreenIn } from "@/server/studio/schemas";

/** Kit chats: build or change one screen of the approved screen plan. */
export const POST = route<{ chatId: string }>(async (ctx, req, { chatId }) => {
  const user = await authenticate(ctx, req);
  return json(await buildScreen(ctx, user, chatId, await readJson(req, BuildScreenIn)));
});
