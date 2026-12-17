import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import type { AddressInfo } from "node:net";
import { afterEach, describe, expect, it } from "vitest";
import { makeComplete, makeContext, requestBody, stripThinking, type Provider } from "@/server/llm/client";

const qwen = (settings: Record<string, unknown> = {}, over: Partial<Provider> = {}): Provider => ({
  kind: "vllm",
  base_url: "http://x/v1",
  model: "Qwen/Qwen3-32B",
  api_key_encrypted: "",
  settings_json: settings,
  ...over,
});

describe("requestBody", () => {
  it("uses Qwen's recommended sampling, with thinking only for plans", () => {
    const build = requestBody(qwen({ reasoning_effort: "medium" }), [], { task: "build", temperature: 0.15 });
    expect(build).toMatchObject({ temperature: 0.7, top_p: 0.8, top_k: 20, stream: true, chat_template_kwargs: { enable_thinking: false } });
    const plan = requestBody(qwen({ reasoning_effort: "medium" }), [], { task: "plan" });
    expect(plan).toMatchObject({ temperature: 0.6, top_p: 0.95, top_k: 20, chat_template_kwargs: { enable_thinking: true } });
    // "low" (the default) keeps thinking off, as before.
    expect(requestBody(qwen(), [], { task: "plan" }).chat_template_kwargs).toEqual({ enable_thinking: false });
  });

  it("keeps the app's temperature for other models and sends top_k only where it is understood", () => {
    const body = requestBody(qwen({}, { model: "llama3", kind: "ollama" }), [], { task: "build", temperature: 0.15 });
    expect(body.temperature).toBe(0.15);
    expect(body).not.toHaveProperty("top_k");
    expect(body).not.toHaveProperty("chat_template_kwargs");
    const ollamaQwen = requestBody(qwen({}, { kind: "ollama" }), [], { task: "build" });
    expect(ollamaQwen).toMatchObject({ temperature: 0.7, top_p: 0.8 });
    expect(ollamaQwen).not.toHaveProperty("top_k");
  });

  it("lets an admin set sampling per task", () => {
    const body = requestBody(qwen({ sampling: { build: { temperature: 0.3, presence_penalty: 1 } } }), [], { task: "build" });
    expect(body).toMatchObject({ temperature: 0.3, presence_penalty: 1 });
    expect(body).not.toHaveProperty("top_p");
  });

  it("asks for JSON of a shape unless structured outputs are switched off", () => {
    const schema = { name: "plan", schema: { type: "object" } };
    expect(requestBody(qwen(), [], { task: "plan", schema }).response_format).toEqual({ type: "json_schema", json_schema: schema });
    expect(requestBody(qwen({ structured_output: false }), [], { task: "plan", schema })).not.toHaveProperty("response_format");
    expect(requestBody(qwen(), [], { task: "plan", schema, maxTokens: 900 }).max_tokens).toBe(900);
  });
});

describe("stripThinking", () => {
  it("removes thinking blocks, an opened-by-the-template block and an unclosed one", () => {
    expect(stripThinking("<think>hmm</think>\nAnswer")).toBe("Answer");
    expect(stripThinking("planning…\n</think>\n{\"a\":1}")).toBe('{"a":1}');
    expect(stripThinking("Answer <think>never closed")).toBe("Answer");
  });
});

// A fake model server: each test sets how it answers.
let server: Server | undefined;
let handler: (req: IncomingMessage, body: Record<string, unknown>, res: ServerResponse) => void = () => {};
const seen: Record<string, unknown>[] = [];
afterEach(() => {
  server?.close();
  server = undefined;
  seen.length = 0;
});
async function modelServer(): Promise<string> {
  server = createServer((req, res) => {
    let raw = "";
    req.on("data", (c) => (raw += c));
    req.on("end", () => {
      const body = raw ? JSON.parse(raw) : {};
      seen.push(body);
      handler(req, body, res);
    });
  });
  await new Promise<void>((r) => server!.listen(0, "127.0.0.1", r));
  return `http://127.0.0.1:${(server!.address() as AddressInfo).port}/v1`;
}
const chunk = (o: unknown) => `data: ${JSON.stringify(o)}\n\n`;
function stream(res: ServerResponse, parts: string[], finish = "stop", reasoning = false) {
  res.writeHead(200, { "Content-Type": "text/event-stream" });
  if (reasoning) res.write(chunk({ choices: [{ delta: { reasoning: "let me think" } }] }));
  for (const p of parts) res.write(chunk({ choices: [{ delta: { content: p } }] }));
  res.write(chunk({ choices: [{ delta: {}, finish_reason: finish }] }));
  res.write(chunk({ choices: [], usage: { prompt_tokens: 7, completion_tokens: 9 } }));
  res.end("data: [DONE]\n\n");
}

describe("makeComplete", () => {
  const complete = makeComplete("x".repeat(32));

  it("streams the answer, reports thinking, text so far, usage and why it stopped", async () => {
    const base = await modelServer();
    handler = (_req, _body, res) => stream(res, ["<!DOCTYPE html>", "<html>", "</html>"], "length", true);
    const texts: string[] = [];
    let thought = false;
    const [text, usage] = await complete(qwen({}, { base_url: base }), [{ role: "user", content: "hi" }], {
      task: "build",
      onText: (t) => texts.push(t),
      onThinking: () => (thought = true),
    });
    expect(text).toBe("<!DOCTYPE html><html></html>");
    expect(usage).toEqual({ prompt_tokens: 7, completion_tokens: 9, finish_reason: "length" });
    expect(thought).toBe(true);
    expect(texts.at(-1)).toBe(text);
    expect(seen[0]).toMatchObject({ stream: true, stream_options: { include_usage: true } });
  });

  it("asks again without response_format when the server rejects it", async () => {
    const base = await modelServer();
    handler = (_req, body, res) => {
      if (body.response_format) {
        res.writeHead(400).end("unknown field response_format");
        return;
      }
      stream(res, ['{"summary":"ok"}']);
    };
    const [text] = await complete(qwen({}, { base_url: base }), [], { task: "plan", schema: { name: "p", schema: {} } });
    expect(text).toBe('{"summary":"ok"}');
    expect(seen.map((b) => "response_format" in b)).toEqual([true, false]);
  });

  it("reads a server that answers with plain JSON", async () => {
    const base = await modelServer();
    handler = (_req, _body, res) =>
      res.writeHead(200, { "Content-Type": "application/json" }).end(JSON.stringify({ choices: [{ message: { content: "<think>x</think>Hi" }, finish_reason: "stop" }], usage: { prompt_tokens: 1 } }));
    expect(await complete(qwen({}, { base_url: base }), [], { task: "build" })).toEqual(["Hi", { prompt_tokens: 1, finish_reason: "stop" }]);
  });

  it("stops when the model goes quiet for longer than the time limit", async () => {
    const base = await modelServer();
    handler = (_req, _body, res) => {
      res.writeHead(200, { "Content-Type": "text/event-stream" });
      res.write(chunk({ choices: [{ delta: { content: "<html>" } }] })); // then nothing
    };
    await expect(complete(qwen({ timeout_seconds: 0.3 }, { base_url: base }), [], { task: "build" })).rejects.toThrow("sent nothing for 0.3 seconds");
  });

  it("stops when the caller cancels", async () => {
    const base = await modelServer();
    handler = (_req, _body, res) => res.writeHead(200, { "Content-Type": "text/event-stream" }).write(": waiting\n\n");
    const stop = new AbortController();
    setTimeout(() => stop.abort(), 100);
    await expect(complete(qwen({}, { base_url: base }), [], { task: "build", signal: stop.signal })).rejects.toThrow("cancelled");
  });

  it("explains a server error", async () => {
    const base = await modelServer();
    handler = (_req, _body, res) => res.writeHead(500).end("boom");
    await expect(complete(qwen({}, { base_url: base }), [], { task: "build" })).rejects.toThrow("The model server answered 500: boom");
  });
});

describe("makeContext", () => {
  it("prefers the provider's setting, else reads vLLM's max_model_len and remembers it", async () => {
    const context = makeContext("x".repeat(32));
    expect(await context(qwen({ context_tokens: 16000 }))).toBe(16000);
    const base = await modelServer();
    let asked = 0;
    handler = (_req, _body, res) => {
      asked++;
      res.writeHead(200, { "Content-Type": "application/json" }).end(JSON.stringify({ data: [{ id: "Qwen/Qwen3-32B", max_model_len: 40960 }] }));
    };
    expect(await context(qwen({}, { base_url: base }))).toBe(40960);
    expect(await context(qwen({}, { base_url: base }))).toBe(40960);
    expect(asked).toBe(1);
  });
});
