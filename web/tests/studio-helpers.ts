/** Shared helpers for the studio tests: a fake model, a saved provider, a chat. */
import { expect } from "vitest";
import { eq } from "drizzle-orm";
import { hashPassword } from "@/server/auth/passwords";
import { users } from "@/server/db/schema";
import type { ChatMessage, LlmOptions, Provider, Usage } from "@/server/llm/client";
import { bearer, type TestApp } from "./helpers";
import { insertRow } from "@/server/db/rows";

export const HTML_ANSWER = "Built a login screen.\n```html\n<!DOCTYPE html><html><body><h1>Login</h1></body></html>\n```";

/** A scripted answer: its text, and optionally why it stopped ("length": cut off). */
export type FakeAnswer = string | { text: string; finish_reason?: string };

export interface FakeLlm {
  (provider: Provider, messages: ChatMessage[], options: LlmOptions): Promise<[string, Usage]>;
  calls: ChatMessage[][];
  options: LlmOptions[];
}

/** Answers with each item of `answers` in turn (the last one repeats), or throws when `fail`. */
export function fakeLlm(answers: FakeAnswer | FakeAnswer[] = HTML_ANSWER, fail = false): FakeLlm {
  const queue = Array.isArray(answers) ? [...answers] : [answers];
  const calls: ChatMessage[][] = [];
  const options: LlmOptions[] = [];
  const fn = async (_p: Provider, messages: ChatMessage[], o: LlmOptions): Promise<[string, Usage]> => {
    calls.push(messages);
    options.push(o);
    if (fail) throw new Error("model server is down");
    const next = queue.length > 1 ? queue.shift()! : queue[0];
    const { text, finish_reason = "stop" } = typeof next === "string" ? { text: next } : next;
    o?.onText?.(text);
    return [text, { prompt_tokens: 10, completion_tokens: 20, finish_reason }];
  };
  return Object.assign(fn, { calls, options });
}

export async function provider(app: TestApp, adminToken: string): Promise<string> {
  const r = await app.client.post(
    "/api/llm/providers",
    { name: "Qwen", kind: "vllm", base_url: "http://qwen:8000/v1", model: "qwen3", api_key: "sk-secret" },
    bearer(adminToken),
  );
  expect(r.status, await r.clone().text()).toBe(200);
  const id = (await r.json()).id as string;
  expect((await app.client.post("/api/llm/active", { id }, bearer(adminToken))).status).toBe(204);
  return id;
}

export async function chat(app: TestApp, token: string, title = "Login") {
  const r = await app.client.post("/api/chats", { title, project_id: null, input: "prompt" }, bearer(token));
  expect(r.status, await r.clone().text()).toBe(200);
  return r.json();
}

export const THIRD = "neha@njgroup.in";
export const THIRD_PW = "Third-pass-123!";

/** A third, plain user. */
export async function third(app: TestApp, status = "active"): Promise<string> {
  const u = await insertRow(app.ctx.db, users, { email: THIRD, name: "Neha Joshi", password_hash: await hashPassword(THIRD_PW), status, role: "user" });
  return u.id;
}

export async function userId(app: TestApp, email: string): Promise<string> {
  const [u] = await app.ctx.db.select({ id: users.id }).from(users).where(eq(users.email, email));
  return u.id;
}
