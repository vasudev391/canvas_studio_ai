/**
 * Calls the self-hosted model (OpenAI-compatible: vLLM, Ollama, LM Studio, llama.cpp).
 * `complete` is the default; tests and other setups put any function with the same
 * signature on ctx.llm.
 *
 * Answers are streamed from the server even when nobody watches, so the time limit is
 * "no new text for N seconds" rather than "the whole answer within N seconds".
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
  /** "stop" when the model finished, "length" when it ran out of output tokens. */
  finish_reason?: string;
}

/** What the call is for: it picks thinking and sampling. */
export type Task = "plan" | "build" | "srs";

export interface LlmOptions {
  task: Task;
  /** The app's own temperature, used for models without recommended settings. */
  temperature?: number;
  /** Output tokens for this call; the provider's max_output_tokens (8192) by default. */
  maxTokens?: number;
  /** Ask the server to answer with JSON of this shape (structured outputs). */
  schema?: { name: string; schema: Record<string, unknown> };
  /** Stops the call, e.g. when the person closes the page. */
  signal?: AbortSignal;
  /** The answer so far (thinking left out), called as it grows. */
  onText?: (text: string) => void;
  /** Called while the model is thinking, before the answer starts. */
  onThinking?: () => void;
}

export type LlmCall = (provider: Provider, messages: ChatMessage[], options: LlmOptions) => Promise<[string, Usage]>;
export type LlmProbe = (provider: Provider) => Promise<Record<string, unknown>>;
/** The model's context window in tokens, or null when the server doesn't say. */
export type LlmContext = (provider: Provider) => Promise<number | null>;

type S = Record<string, unknown>;
const str = (v: unknown, d = "") => (typeof v === "string" && v ? v : d);
const settingsOf = (p: Provider) => (p.settings_json ?? {}) as S;

function headers(p: Provider, keySecret: string): Record<string, string> {
  const s = settingsOf(p);
  const h: Record<string, string> = { ...((s.extra_headers as Record<string, string>) ?? {}) };
  const key = p.api_key_encrypted ? decrypt(p.api_key_encrypted, keySecret) : "";
  if (key) h[str(s.auth_header, "Authorization")] = `${typeof s.auth_prefix === "string" ? s.auth_prefix : "Bearer "}${key}`;
  return h;
}

/** Qwen models get Qwen's thinking switch and Qwen's recommended sampling. */
export const isQwen = (p: Provider) => settingsOf(p).qwen === true || p.model.toLowerCase().includes("qwen");

/**
 * Thinking helps planning and reading documents. Building HTML doesn't need it, and
 * thinking would use up the output tokens the page needs.
 */
export function thinks(p: Provider, task: Task): boolean {
  if (task === "build") return false;
  return !["off", "low"].includes(str(settingsOf(p).reasoning_effort, "low"));
}

export interface Sampling {
  temperature?: number;
  top_p?: number;
  top_k?: number;
  min_p?: number;
  presence_penalty?: number;
}

/**
 * Sampling for one call: the provider's own `sampling.<task>` settings when an admin set
 * them, else Qwen's recommended values for Qwen models (thinking: 0.6 / 0.95 / 20,
 * no thinking: 0.7 / 0.8 / 20), else just the app's temperature.
 */
export function sampling(p: Provider, task: Task, fallbackTemperature?: number): Sampling {
  const own = (settingsOf(p).sampling as Record<string, Sampling> | undefined)?.[task];
  if (own && typeof own === "object") return own;
  if (isQwen(p)) return thinks(p, task) ? { temperature: 0.6, top_p: 0.95, top_k: 20, min_p: 0 } : { temperature: 0.7, top_p: 0.8, top_k: 20, min_p: 0 };
  return fallbackTemperature === undefined ? {} : { temperature: fallbackTemperature };
}

/** top_k and min_p aren't OpenAI fields; only servers that take them get them. */
const TAKES_TOP_K = new Set(["vllm", "llamaCpp"]);

export function requestBody(p: Provider, messages: ChatMessage[], o: LlmOptions, withSchema = true): S {
  const s = settingsOf(p);
  const body: S = {
    model: p.model,
    messages,
    max_tokens: o.maxTokens ?? (Number(s.max_output_tokens) || 8192),
    stream: true,
    stream_options: { include_usage: true },
  };
  for (const [k, v] of Object.entries(sampling(p, o.task, o.temperature))) {
    if (v === undefined || v === null) continue;
    if ((k === "top_k" || k === "min_p") && !TAKES_TOP_K.has(p.kind)) continue;
    body[k] = v;
  }
  // Qwen3 on vLLM: the chat template's switch works on every vLLM version.
  if (p.kind === "vllm" && isQwen(p)) body.chat_template_kwargs = { enable_thinking: thinks(p, o.task) };
  if (withSchema && o.schema && s.structured_output !== false) {
    body.response_format = { type: "json_schema", json_schema: { name: o.schema.name, schema: o.schema.schema } };
  }
  return body;
}

/**
 * Removes Qwen's thinking from an answer: <think>…</think> blocks, thinking the chat
 * template opened (the answer then holds only its closing tag) and thinking that was cut
 * off before it closed.
 */
export function stripThinking(text: string): string {
  let t = text.replace(/<think>[\s\S]*?<\/think>/g, "");
  const close = t.indexOf("</think>");
  if (close >= 0) t = t.slice(close + "</think>".length);
  const open = t.indexOf("<think>");
  if (open >= 0) t = t.slice(0, open);
  return t.trim();
}

class ModelError extends Error {
  constructor(
    message: string,
    readonly status = 0,
  ) {
    super(message);
  }
}

/** Reads an OpenAI-style event stream: content, thinking, usage and why it stopped. */
async function readStream(res: Response, o: LlmOptions, touch: () => void): Promise<[string, Usage]> {
  const reader = res.body!.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  let raw = "";
  const usage: Usage = {};
  let shown = "";
  let lastEmit = 0;
  const emit = (force = false) => {
    if (!o.onText) return;
    const now = Date.now();
    if (!force && now - lastEmit < 150) return;
    const visible = stripThinking(raw);
    if (visible !== shown) {
      shown = visible;
      lastEmit = now;
      o.onText(visible);
    }
  };
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    touch();
    buffer += decoder.decode(value, { stream: true });
    let nl: number;
    while ((nl = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, nl).trim();
      buffer = buffer.slice(nl + 1);
      if (!line.startsWith("data:")) continue;
      const data = line.slice(5).trim();
      if (data === "[DONE]") continue;
      let chunk: { choices?: { delta?: { content?: string | null; reasoning?: string | null; reasoning_content?: string | null }; finish_reason?: string | null }[]; usage?: Usage };
      try {
        chunk = JSON.parse(data);
      } catch {
        continue;
      }
      if (chunk.usage) Object.assign(usage, { prompt_tokens: chunk.usage.prompt_tokens, completion_tokens: chunk.usage.completion_tokens });
      const choice = chunk.choices?.[0];
      if (!choice) continue;
      if (choice.finish_reason) usage.finish_reason = choice.finish_reason;
      const delta = choice.delta ?? {};
      if (delta.reasoning || delta.reasoning_content) o.onThinking?.();
      if (delta.content) {
        raw += delta.content;
        // Thinking inside the content (no reasoning parser on the server) counts as thinking.
        if (o.onThinking && raw.includes("<think>") && !raw.includes("</think>")) o.onThinking();
        emit();
      }
    }
  }
  emit(true);
  return [stripThinking(raw), usage];
}

export function makeComplete(keySecret: string): LlmCall {
  return async (provider, messages, options) => {
    const s = settingsOf(provider);
    const url = provider.base_url.replace(/\/+$/, "") + str(s.chat_path, "/chat/completions");
    // Idle limit: no new text for this long stops the call. The hard limit stops a model that never ends.
    const idleMs = (Number(s.timeout_seconds) || 180) * 1000;
    const hardMs = Math.max(idleMs, (Number(s.max_seconds) || 900) * 1000);

    const attempt = async (withSchema: boolean): Promise<[string, Usage]> => {
      const idle = new AbortController();
      let timer = setTimeout(() => idle.abort(new ModelError(`The model sent nothing for ${idleMs / 1000} seconds.`)), idleMs);
      const touch = () => {
        clearTimeout(timer);
        timer = setTimeout(() => idle.abort(new ModelError(`The model sent nothing for ${idleMs / 1000} seconds.`)), idleMs);
      };
      const signals = [idle.signal, AbortSignal.timeout(hardMs)];
      if (options.signal) signals.push(options.signal);
      const signal = AbortSignal.any(signals);
      try {
        let res: Response;
        try {
          res = await fetch(url, {
            method: "POST",
            headers: { "Content-Type": "application/json", Accept: "text/event-stream", ...headers(provider, keySecret) },
            body: JSON.stringify(requestBody(provider, messages, options, withSchema)),
            signal,
          });
        } catch (e) {
          throw new ModelError(`Couldn't reach the model server at ${provider.base_url}: ${reason(e, signal)}`);
        }
        if (res.status >= 400) throw new ModelError(`The model server answered ${res.status}: ${(await res.text()).slice(0, 300)}`, res.status);
        touch();
        try {
          if (!(res.headers.get("content-type") ?? "").includes("text/event-stream")) {
            // A server that ignores stream: true answers with one JSON body.
            const data = (await res.json()) as { choices: { message: { content?: string }; finish_reason?: string }[]; usage?: Usage };
            const text = stripThinking(data.choices?.[0]?.message?.content ?? "");
            options.onText?.(text);
            return [text, { ...(data.usage ?? {}), finish_reason: data.choices?.[0]?.finish_reason }];
          }
          return await readStream(res, options, touch);
        } catch (e) {
          throw new ModelError(`The model stopped answering: ${reason(e, signal)}`);
        }
      } finally {
        clearTimeout(timer);
      }
    };

    try {
      return await attempt(true);
    } catch (e) {
      // Servers without structured outputs reject response_format: ask again without it.
      if (e instanceof ModelError && e.status === 400 && options.schema) return attempt(false);
      throw e;
    }
  };
}

function reason(e: unknown, signal: AbortSignal): string {
  if (signal.aborted) {
    const r = signal.reason;
    if (r instanceof ModelError) return r.message;
    if (r instanceof DOMException && r.name === "TimeoutError") return "it took longer than the time limit.";
    return "the request was cancelled.";
  }
  return e instanceof Error ? e.message : String(e);
}

type ModelsAnswer = { data?: { id?: string; max_model_len?: number }[] };

async function listModels(provider: Provider, keySecret: string, timeoutMs = 15_000): Promise<{ url: string; data: ModelsAnswer }> {
  const s = settingsOf(provider);
  const url = provider.base_url.replace(/\/+$/, "") + str(s.models_path, "/models");
  const res = await fetch(url, { headers: headers(provider, keySecret), signal: AbortSignal.timeout(timeoutMs) });
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return { url, data: (await res.json()) as ModelsAnswer };
}

/** GET {base}{models_path}: is the server up, and does it serve the model? */
export function makeProbe(keySecret: string): LlmProbe {
  return async (provider) => {
    const s = settingsOf(provider);
    const url = provider.base_url.replace(/\/+$/, "") + str(s.models_path, "/models");
    const start = performance.now();
    let data: ModelsAnswer;
    try {
      ({ data } = await listModels(provider, keySecret));
    } catch (e) {
      return { ok: false, message: `Couldn't reach ${url}: ${e instanceof Error ? e.message : e}`, models: [], model_found: false };
    }
    const models = (data.data ?? []).map((m) => m.id ?? "");
    const found = models.includes(provider.model);
    return {
      ok: true,
      message: found ? "Connected." : `Connected, but '${provider.model}' isn't in the server's model list.`,
      latency_ms: Math.round(performance.now() - start),
      models,
      model_found: found,
      context_tokens: data.data?.find((m) => m.id === provider.model)?.max_model_len ?? null,
    };
  };
}

/**
 * The context window: the provider's `context_tokens` setting, else what vLLM reports as
 * max_model_len (remembered for 10 minutes), else null (unknown: no budget check).
 */
export function makeContext(keySecret: string): LlmContext {
  const known = new Map<string, { at: number; tokens: number | null }>();
  return async (provider) => {
    const own = Number(settingsOf(provider).context_tokens);
    if (own > 0) return own;
    const key = `${provider.base_url}|${provider.model}`;
    const hit = known.get(key);
    if (hit && Date.now() - hit.at < 600_000) return hit.tokens;
    let tokens: number | null = null;
    try {
      const { data } = await listModels(provider, keySecret, 5_000);
      tokens = data.data?.find((m) => m.id === provider.model)?.max_model_len ?? null;
    } catch {
      tokens = null;
    }
    known.set(key, { at: Date.now(), tokens });
    return tokens;
  };
}
