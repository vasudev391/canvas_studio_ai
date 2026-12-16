import type { Picked } from "./files";

/** A first request typed on the home page, handed to the new chat's page to send. Lives in this tab's memory only. */
const pending = new Map<string, { prompt: string; files: Picked[] }>();

export const setPending = (chatId: string, value: { prompt: string; files: Picked[] }) => pending.set(chatId, value);

export function takePending(chatId: string) {
  const v = pending.get(chatId);
  pending.delete(chatId);
  return v;
}
