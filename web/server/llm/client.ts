/**
 * Calls the self-hosted model (OpenAI-compatible: vLLM, Ollama, LM Studio, llama.cpp).
 * `complete` is the default; tests and other setups put any function with the same
 * signature on ctx.llm.
 */
import type { llmProviders } from "../db/schema";
import { decrypt } from "./secrets";

export type Provider = Pick<typeof llmProviders.$inferSelect, "kind" | "base_url" | "model" | "api_key_encrypted" | "settings_json">;

export type ContentPart = { type: "text"; text: string } | { type: "image_url"; image_url: { url: string } };
export interface ChatMessage {
  role: "system" | "user" | "assistant";
  content: string | ContentPart[];
}
export interface Usage {
  prompt_tokens?: number;
  completion_tokens?: number;
}

export type LlmCall = (provider: Provider, messages: ChatMessage[], temperature: number) => Promise<[string, Usage]>;
export type LlmProbe = (provider: Provider) => Promise<Record<string, unknown>>;

type S = Record<string, unknown>;
const str = (v: unknown, d = "") => (typeof v === "string" && v ? v : d);

function headers(p: Provider, keySecret: string): Record<string, string> {
  const s = (p.settings_json ?? {}) as S;
  const h: Record<string, string> = { ...((s.extra_headers as Record<string, string>) ?? {}) };
  const key = p.api_key_encrypted ? decrypt(p.api_key_encrypted, keySecret) : "";
  if (key) h[str(s.auth_header, "Authorization")] = `${typeof s.auth_prefix === "string" ? s.auth_prefix : "Bearer "}${key}`;
  return h;
}

export const stripThinking = (text: string) => text.replace(/<think>[\s\S]*?<\/think>/g, "").trim();

export function makeComplete(keySecret: string): LlmCall {
  return async (provider, messages, temperature) => {
    const s = (provider.settings_json ?? {}) as S;
    const body: S = {
      model: provider.model,
      messages,
      temperature,
      max_tokens: Number(s.max_output_tokens) || 8192,
      stream: false,
    };
    if (provider.kind === "vllm" && provider.model.toLowerCase().includes("qwen")) {
      body.chat_template_kwargs = { enable_thinking: !["off", "low"].includes(str(s.reasoning_effort, "low")) };
    }
    const url = provider.base_url.replace(/\/+$/, "") + str(s.chat_path, "/chat/completions");
    let res: Response;
    try {
      res = await fetch(url, {
        method: "POST",
        headers: { "Content-Type": "application/json", ...headers(provider, keySecret) },
        body: JSON.stringify(body),
        signal: AbortSignal.timeout((Number(s.timeout_seconds) || 180) * 1000),
      });
    } catch (e) {
      throw new Error(`Couldn't reach the model server at ${provider.base_url}: ${e instanceof Error ? e.message : e}`);
    }
    if (res.status >= 400) throw new Error(`The model server answered ${res.status}: ${(await res.text()).slice(0, 300)}`);
    const data = (await res.json()) as { choices: { message: { content?: string } }[]; usage?: Usage };
    return [stripThinking(data.choices?.[0]?.message?.content ?? ""), data.usage ?? {}];
  };
}

/** GET {base}{models_path}: is the server up, and does it serve the model? */
export function makeProbe(keySecret: string): LlmProbe {
  return async (provider) => {
    const s = (provider.settings_json ?? {}) as S;
    const url = provider.base_url.replace(/\/+$/, "") + str(s.models_path, "/models");
    const start = performance.now();
    let models: string[];
    try {
      const res = await fetch(url, { headers: headers(provider, keySecret), signal: AbortSignal.timeout(15_000) });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const data = (await res.json()) as { data?: { id?: string }[] };
      models = (data.data ?? []).map((m) => m.id ?? "");
    } catch (e) {
      return { ok: false, message: `Couldn't reach ${url}: ${e instanceof Error ? e.message : e}`, models: [], model_found: false };
    }
    const found = models.includes(provider.model);
    return {
      ok: true,
      message: found ? "Connected." : `Connected, but '${provider.model}' isn't in the server's model list.`,
      latency_ms: Math.round(performance.now() - start),
      models,
      model_found: found,
    };
  };
}
