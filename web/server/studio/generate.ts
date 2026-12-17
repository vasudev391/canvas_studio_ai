/** Planning, generation and SRS reading: the calls that go to the model. */
import { mkdirSync, readFileSync, existsSync, writeFileSync } from "node:fs";
import path from "node:path";
import { count, desc, eq } from "drizzle-orm";
import { ownChat } from "../collab/access";
import type { Ctx } from "../context";
import { attachments, chats, designProfiles, messages, projects, revisions, styles, type Chat, type User } from "../db/schema";
import { HttpError } from "../errors";
import * as htmlFiles from "../files/html";
import * as limits from "../limits";
import type { ChatMessage, ContentPart, LlmOptions, Usage } from "../llm/client";
import {
  CONTINUE,
  JSON_REPAIR,
  PLAN_SCHEMA,
  PLAN_SYSTEM,
  SRS_SCHEMA,
  SRS_SYSTEM,
  cleanPlan,
  extractHtml,
  extractJson,
  htmlRepair,
  planText,
  systemPrompt,
  type Plan,
} from "../llm/prompts";
import { getProvider, type ProviderRow } from "../llm/providers";
import { checkHtml } from "./checks";
import { revisionJson } from "./json";
import { resolvedFor } from "../kits/service";
import type { FileInput } from "./schemas";
import { insertRow } from "../db/rows";

const DOC_CHARS = 60000;

const label = (n: number) => (n < 26 ? String.fromCharCode(65 + n) : `R${n + 1}`);
const errText = (e: unknown) => (e instanceof Error ? e.message : String(e));
const tokens = (u: Usage) => ({ prompt_tokens: Number(u.prompt_tokens ?? 0), completion_tokens: Number(u.completion_tokens ?? 0) });
const seconds = (start: number) => (performance.now() - start) / 1000;

async function saveFiles(ctx: Ctx, user: User, messageId: string, files: FileInput[]): Promise<void> {
  const max = await limits.maxUploadBytes(ctx);
  const folder = path.join(ctx.settings.STORAGE_DIR, "uploads", user.id);
  for (const f of files) {
    const raw = f.data_url?.includes(",") ? Buffer.from(f.data_url.split(",", 2)[1], "base64") : Buffer.alloc(0);
    const size = raw.length || Buffer.byteLength(f.text ?? "");
    if (size > max) throw new HttpError(422, `${f.name} is bigger than ${Math.floor(max / (1024 * 1024))} MB.`);
    const id = crypto.randomUUID();
    let storagePath = "";
    if (raw.length) {
      mkdirSync(folder, { recursive: true });
      storagePath = path.join(folder, `${id}-${f.name.replace(/[^\w.-]/g, "_").slice(0, 100)}`);
      writeFileSync(storagePath, raw);
    }
    await ctx.db.insert(attachments).values({
      id,
      message_id: messageId,
      user_id: user.id,
      file_name: f.name,
      mime: f.mime,
      size_bytes: size,
      storage_path: storagePath,
      text_excerpt: (f.text ?? "").slice(0, DOC_CHARS),
      created_at: ctx.now(),
    });
  }
}

/** The design profile to follow: a shared style, else the reference project. */
async function reference(ctx: Ctx, chat: Chat): Promise<[Record<string, unknown> | null, string | null]> {
  if (chat.style_id) {
    const [st] = await ctx.db.select().from(styles).where(eq(styles.id, chat.style_id));
    return st && !st.deleted_at ? [st.profile_json, `${st.name} (shared style)`] : [null, null];
  }
  if (chat.project_id) {
    const [row] = await ctx.db.select().from(designProfiles).where(eq(designProfiles.project_id, chat.project_id));
    const [proj] = await ctx.db.select().from(projects).where(eq(projects.id, chat.project_id));
    return [row?.profile_json ?? null, proj?.name ?? null];
  }
  return [null, null];
}

/** Characters per token, kept low (HTML and code pack few characters into a token) so estimates err on the safe side. */
const CHARS_PER_TOKEN = 3;
const IMAGE_TOKENS = 1500;
const MARGIN_TOKENS = 512;

/** The user turn: text plus documents (each cut to `docChars`), and screenshots when the model reads images. */
function content(text: string, files: FileInput[], vision: boolean, docChars = DOC_CHARS): string | ContentPart[] {
  for (const f of files) if (f.text) text += `\n\n--- ${f.name} ---\n${f.text.slice(0, docChars)}`;
  const images = files.filter((f) => f.data_url && f.mime.startsWith("image/"));
  if (vision && images.length) {
    return [{ type: "text", text }, ...images.map((f) => ({ type: "image_url" as const, image_url: { url: f.data_url! } }))];
  }
  return text;
}

/** A rough token count for a request. */
function estimate(msgs: ChatMessage[]): number {
  let chars = 0;
  let images = 0;
  for (const m of msgs) {
    if (typeof m.content === "string") chars += m.content.length;
    else
      for (const part of m.content) {
        if (part.type === "text") chars += part.text.length;
        else images++;
      }
  }
  return Math.ceil(chars / CHARS_PER_TOKEN) + images * IMAGE_TOKENS;
}

interface Fitted {
  msgs: ChatMessage[];
  maxTokens: number;
  /** Things the person should know: documents shortened, screenshots skipped. */
  notices: string[];
}

/**
 * Builds the request and makes it fit the model's context window: documents are shortened
 * first, then the answer's token budget (never below `minOut`). Too long even then: 422.
 */
async function fit(ctx: Ctx, provider: ProviderRow, system: string, text: string, files: FileInput[], minOut: number): Promise<Fitted> {
  const vision = Boolean(settingsOf(provider).vision);
  const notices: string[] = [];
  const images = files.filter((f) => f.data_url && f.mime.startsWith("image/")).length;
  if (images && !vision) {
    notices.push(`Skipped ${images} screenshot${images === 1 ? "" : "s"}: this AI model can't read images. Ask an admin to switch on "Reads images" for a model that can, or describe the screen in words.`);
  }
  const build = (docChars: number): ChatMessage[] => [
    { role: "system", content: system },
    { role: "user", content: content(text, files, vision, docChars) },
  ];
  let maxTokens = Number(settingsOf(provider).max_output_tokens) || 8192;
  let msgs = build(DOC_CHARS);
  const window = (await ctx.llmContext?.(provider)) ?? null;
  if (!window) return { msgs, maxTokens, notices };

  const room = () => window - estimate(msgs) - MARGIN_TOKENS;
  const docs = files.filter((f) => f.text);
  if (room() < maxTokens && docs.length) {
    const docTokens = Math.ceil(docs.reduce((n, f) => n + Math.min(f.text!.length, DOC_CHARS), 0) / CHARS_PER_TOKEN);
    const keep = Math.max(0, docTokens - (maxTokens - room()));
    const perDoc = Math.floor((keep * CHARS_PER_TOKEN) / docs.length);
    msgs = build(perDoc);
    notices.push(
      perDoc > 0
        ? `Used the first ${perDoc.toLocaleString("en")} characters of each document so the request fits the AI model.`
        : "Left the documents out: with this chat's current screen there was no room for them in the AI model.",
    );
  }
  if (room() < maxTokens) maxTokens = room();
  if (maxTokens < minOut) {
    throw new HttpError(
      422,
      `This request is too long for the AI model (about ${estimate(msgs).toLocaleString("en")} tokens; it takes ${window.toLocaleString("en")} in all). Shorten the request or documents, or start a new chat.`,
    );
  }
  return { msgs, maxTokens, notices };
}

/** Live progress for a streaming client: the answer so far, and what the model is doing. */
export interface Live {
  signal?: AbortSignal;
  text?: (soFar: string) => void;
  status?: (stage: "thinking" | "writing" | "continuing" | "repairing") => void;
}

const addUsage = (a: Usage, b: Usage): Usage => ({
  prompt_tokens: Number(a.prompt_tokens ?? 0) + Number(b.prompt_tokens ?? 0),
  completion_tokens: Number(a.completion_tokens ?? 0) + Number(b.completion_tokens ?? 0),
  finish_reason: b.finish_reason,
});

/** One model call with live progress; `prefix` is shown before the new text (a continuation). */
function call(ctx: Ctx, provider: ProviderRow, msgs: ChatMessage[], options: Omit<LlmOptions, "signal" | "onText" | "onThinking">, live: Live, prefix = "") {
  let writing = false;
  return ctx.llm(provider, msgs, {
    ...options,
    signal: live.signal,
    onThinking: () => live.status?.("thinking"),
    onText: (t) => {
      if (!writing && t) {
        writing = true;
        live.status?.("writing");
      }
      live.text?.(prefix + t);
    },
  });
}

/** A continuation sometimes opens its own code block; drop that so the two halves join. */
const joinContinuation = (first: string, more: string) => first + more.replace(/^\s*```(?:html)?\s*\n/i, "");

/** Files saved with an earlier message: documents as text, images from storage. */
async function storedFiles(ctx: Ctx, messageId: string): Promise<FileInput[]> {
  const rows = await ctx.db.select().from(attachments).where(eq(attachments.message_id, messageId));
  return rows.map((a) => {
    let data_url: string | null = null;
    if (a.storage_path && a.mime.startsWith("image/") && existsSync(a.storage_path)) {
      data_url = `data:${a.mime};base64,` + readFileSync(a.storage_path).toString("base64");
    }
    return { name: a.file_name, mime: a.mime, data_url, text: a.text_excerpt || null };
  });
}

const settingsOf = (p: ProviderRow) => (p.settings_json ?? {}) as Record<string, unknown>;
const temperature = (p: ProviderRow, key: string, d: number) => Number(((settingsOf(p).temperature ?? {}) as Record<string, unknown>)[key] ?? d);

async function addMessage(ctx: Ctx, values: Omit<typeof messages.$inferInsert, "created_at">) {
  const m = await insertRow(ctx.db, messages, { ...values, created_at: ctx.now() });
  return m;
}

const touch = (ctx: Ctx, chat: Chat) => ctx.db.update(chats).set({ updated_at: ctx.now() }).where(eq(chats.id, chat.id));

/** A note in the chat for things the person should know about this answer. */
async function notify(ctx: Ctx, chat: Chat, notices: string[]) {
  if (notices.length) await addMessage(ctx, { chat_id: chat.id, sender: "ai", text: notices.join("\n") });
}

/**
 * Asks for JSON (a plan or a screen list): structured outputs where the server has them,
 * and one repair request when the answer still isn't usable JSON.
 */
async function askJson(
  ctx: Ctx,
  provider: ProviderRow,
  msgs: ChatMessage[],
  options: Omit<LlmOptions, "signal" | "onText" | "onThinking">,
  live: Live,
  usable: (d: Record<string, unknown> | null) => boolean,
): Promise<[Record<string, unknown> | null, Usage]> {
  let [answer, usage] = await call(ctx, provider, msgs, options, live);
  let data = extractJson(answer);
  if (!usable(data)) {
    live.status?.("repairing");
    try {
      const [again, more] = await call(ctx, provider, [...msgs, { role: "assistant", content: answer }, { role: "user", content: JSON_REPAIR }], options, live);
      usage = addUsage(usage, more);
      data = extractJson(again);
      answer = again;
    } catch {
      // keep the first answer's outcome
    }
  }
  return [usable(data) ? data : null, usage];
}

/**
 * Reads the request, documents and screenshots and answers with a plan and questions.
 * Builds nothing; the owner approves through generate().
 */
export async function plan(ctx: Ctx, user: User, body: { chat_id: string; prompt: string; provider_id?: string | null; files: FileInput[] }, live: Live = {}) {
  const chat = await ownChat(ctx, user, body.chat_id);
  await limits.check(ctx, user); // no point planning what can't be built
  const provider = await getProvider(ctx, body.provider_id, user);
  const [, projectName] = await reference(ctx, chat);
  let text = `Request: ${body.prompt}`;
  if (projectName) text += `\nThe screens must follow the reference "${projectName}".`;
  if (chat.kit_id) {
    // Kit chat: analysis happens before the screen plan; the model should know the kit's rules.
    if (!["requirement", "analysis"].includes(chat.stage)) throw new HttpError(409, "This chat is past the analysis step. Change screens from the screen plan instead.");
    const kit = await resolvedFor(ctx, chat.kit_id, chat.kit_version!);
    text += `\nThe screens must use only the design kit "${kit.name}" (widgets: ${kit.widgets.map((w) => w.name).join(", ") || "none"}).`;
    if (kit.rules.length) text += `\nKit rules:\n${kit.rules.map((r) => `${r.id} ${r.text}`).join("\n")}`;
  }
  const { msgs, maxTokens, notices } = await fit(ctx, provider, PLAN_SYSTEM, text, body.files, 1024);
  const userMsg = await addMessage(ctx, { chat_id: chat.id, sender: "user", text: body.prompt });
  await saveFiles(ctx, user, userMsg.id, body.files);
  await notify(ctx, chat, notices);

  const start = performance.now();
  const base = { kind: "plan", provider_id: provider.id, model: provider.model, chat_id: chat.id };
  let data: Record<string, unknown> | null, usage: Usage;
  try {
    [data, usage] = await askJson(
      ctx,
      provider,
      msgs,
      { task: "plan", temperature: temperature(provider, "questions", 0.2), maxTokens, schema: PLAN_SCHEMA },
      live,
      (d) => Boolean(d && (d.summary || d.questions)),
    );
  } catch (e) {
    await addMessage(ctx, { chat_id: chat.id, sender: "ai", text: `The model failed: ${errText(e)}`, error: errText(e).slice(0, 2000) });
    await limits.record(ctx, user, { ...base, success: false, error: errText(e), seconds: seconds(start) });
    throw new HttpError(502, `The model failed: ${errText(e)}`);
  }
  const took = seconds(start);
  if (!data) {
    const msg = "The model didn't send a plan. Try again, or turn off Plan first.";
    await addMessage(ctx, { chat_id: chat.id, sender: "ai", text: msg, error: "no plan" });
    await limits.record(ctx, user, { ...base, success: false, error: "No JSON plan", seconds: took, ...tokens(usage) });
    throw new HttpError(502, msg);
  }
  const planned: Plan = { ...cleanPlan(data), user_message_id: userMsg.id };
  const ai = await addMessage(ctx, { chat_id: chat.id, sender: "ai", text: planned.summary, plan_json: { ...planned } });
  await touch(ctx, chat);
  if (chat.kit_id) await ctx.db.update(chats).set({ stage: "analysis" }).where(eq(chats.id, chat.id));
  await limits.record(ctx, user, { ...base, success: true, seconds: took, ...tokens(usage) });
  const n = body.files.length;
  return { message_id: ai.id, plan: planned, steps: [...(n ? [`Read ${n} file${n === 1 ? "" : "s"}`] : []), ...notices] };
}

/**
 * Builds a page. An answer cut off by the output limit is continued once, and a page that
 * fails the checks (cut off, files from outside) is sent back once for repair.
 */
async function buildPage(ctx: Ctx, provider: ProviderRow, fitted: Fitted, live: Live): Promise<{ answer: string; usage: Usage; steps: string[] }> {
  const window = (await ctx.llmContext?.(provider)) ?? null;
  const options = { task: "build" as const, temperature: temperature(provider, "html", 0.15), maxTokens: fitted.maxTokens };
  const steps: string[] = [];
  let [answer, usage] = await call(ctx, provider, fitted.msgs, options, live);

  // Ran out of output tokens: ask it to carry on from where it stopped.
  if (usage.finish_reason === "length") {
    const msgs: ChatMessage[] = [...fitted.msgs, { role: "assistant", content: answer }, { role: "user", content: CONTINUE }];
    const room = window ? window - estimate(msgs) - MARGIN_TOKENS : fitted.maxTokens;
    if (room >= 512) {
      live.status?.("continuing");
      try {
        const [more, u] = await call(ctx, provider, msgs, { ...options, maxTokens: Math.min(fitted.maxTokens, room) }, live, answer);
        answer = joinContinuation(answer, more);
        usage = addUsage(usage, u);
        steps.push("The answer hit the output limit, so the model continued it.");
      } catch {
        // keep what came; the checks below decide
      }
    }
  }

  const [html] = extractHtml(answer);
  const problems = html ? checkHtml(html) : ["There is no HTML document in the answer, or it is cut off before it ends."];
  if (problems.length) {
    live.status?.("repairing");
    try {
      const msgs: ChatMessage[] = [...fitted.msgs, { role: "assistant", content: answer }, { role: "user", content: htmlRepair(problems) }];
      const room = window ? window - estimate(msgs) - MARGIN_TOKENS : fitted.maxTokens;
      if (room >= 1024) {
        const [fixed, u] = await call(ctx, provider, msgs, { ...options, maxTokens: Math.min(fitted.maxTokens, room) }, live);
        usage = addUsage(usage, u);
        const [better] = extractHtml(fixed);
        const left = better ? checkHtml(better) : null;
        if (better && left && (!html || left.length < problems.length)) {
          answer = fixed;
          steps.push(left.length ? `Fixed part of the page; still: ${left.join(" ")}` : `Fixed: ${problems.join(" ")}`);
        } else if (html) {
          steps.push(`Note: ${problems.join(" ")}`);
        }
      } else if (html) {
        steps.push(`Note: ${problems.join(" ")}`);
      }
    } catch {
      if (html) steps.push(`Note: ${problems.join(" ")}`);
    }
  }
  return { answer, usage, steps };
}

export async function generate(
  ctx: Ctx,
  user: User,
  body: { chat_id: string; prompt: string; provider_id?: string | null; files: FileInput[]; plan_message_id?: string | null; answers: string[] },
  live: Live = {},
) {
  const chat = await ownChat(ctx, user, body.chat_id);
  if (chat.kit_id) throw new HttpError(409, "This chat follows a kit: build its screens from the screen plan.");
  await limits.check(ctx, user);
  const provider = await getProvider(ctx, body.provider_id, user);
  const [profile, projectName] = await reference(ctx, chat);

  let files = body.files;
  let text = body.prompt;
  let planMsg: typeof messages.$inferSelect | undefined;
  let agreed: Plan | undefined;
  if (body.plan_message_id) {
    [planMsg] = await ctx.db.select().from(messages).where(eq(messages.id, body.plan_message_id));
    if (!planMsg || planMsg.chat_id !== chat.id || !planMsg.plan_json) throw new HttpError(404, "That plan wasn't found.");
    const p = planMsg.plan_json as unknown as Plan;
    if (p.status === "approved") throw new HttpError(409, "This plan was already built.");
    agreed = { ...p, answers: body.answers.map((a) => a.slice(0, 500)) };
    const [original] = await ctx.db.select().from(messages).where(eq(messages.id, agreed.user_message_id ?? ""));
    files = original ? await storedFiles(ctx, original.id) : [];
    text = [original?.text ?? "", planText(agreed), body.prompt].filter((x) => x.trim()).join("\n\n");
  }

  const [previous] = await ctx.db
    .select()
    .from(revisions)
    .where(eq(revisions.chat_id, chat.id))
    .orderBy(desc(revisions.created_at), desc(revisions.id))
    .limit(1);
  if (previous) text = `Current prototype (change it as asked, keep the rest):\n\`\`\`html\n${htmlFiles.read(previous)}\n\`\`\`\n\n${text}`;
  // Measured before anything is saved: a request too long for the model changes nothing.
  const fitted = await fit(ctx, provider, systemPrompt(profile, projectName), text, files, 2048);
  if (planMsg && agreed) {
    planMsg.plan_json = { ...agreed, status: "approved" };
    await ctx.db.update(messages).set({ plan_json: planMsg.plan_json }).where(eq(messages.id, planMsg.id));
  }

  const shown = body.prompt.trim() || (planMsg ? "Approved the plan. Build it." : "");
  const userMsg = await addMessage(ctx, { chat_id: chat.id, sender: "user", text: shown });
  if (!planMsg) await saveFiles(ctx, user, userMsg.id, body.files);
  await notify(ctx, chat, fitted.notices);

  const start = performance.now();
  const base = { kind: "generate", provider_id: provider.id, model: provider.model, chat_id: chat.id };
  let answer: string, usage: Usage, steps: string[];
  try {
    ({ answer, usage, steps } = await buildPage(ctx, provider, fitted, live));
  } catch (e) {
    const took = seconds(start);
    if (planMsg) {
      // let them approve again
      await ctx.db.update(messages).set({ plan_json: { ...planMsg.plan_json, status: "waiting" } }).where(eq(messages.id, planMsg.id));
    }
    await addMessage(ctx, { chat_id: chat.id, sender: "ai", text: `The model failed: ${errText(e)}`, error: errText(e).slice(0, 2000) });
    await touch(ctx, chat);
    await limits.record(ctx, user, { ...base, success: false, error: errText(e), seconds: took });
    throw new HttpError(502, `The model failed: ${errText(e)}`);
  }
  const took = seconds(start);

  const [html, note] = extractHtml(answer);
  let revision: typeof revisions.$inferSelect | undefined;
  if (html) {
    const [{ n }] = await ctx.db.select({ n: count() }).from(revisions).where(eq(revisions.chat_id, chat.id));
    const file = htmlFiles.save(ctx.settings, chat, html);
    revision = await insertRow(ctx.db, revisions, {
      ...file,
      chat_id: chat.id,
      label: label(Number(n)),
      note: (note || shown || "Built from the plan").slice(0, 255),
      model: provider.model,
      seconds: Math.round(took * 10) / 10,
      created_by: user.id,
      created_at: ctx.now(),
    });
  }
  const reply = [note || (html ? "Done." : answer.slice(0, 2000)), ...steps].join("\n\n");
  await addMessage(ctx, { chat_id: chat.id, sender: "ai", text: reply, revision_id: revision?.label ?? null, error: html ? "" : "no html" });
  await touch(ctx, chat);
  await limits.record(ctx, user, { ...base, success: Boolean(html), error: html ? "" : "No HTML in the answer", seconds: took, ...tokens(usage) });
  return { reply, revision: revision ? revisionJson(revision) : null, steps: [...fitted.notices, ...steps] };
}

export async function analyze(ctx: Ctx, user: User, body: { provider_id?: string | null; file: FileInput }, live: Live = {}) {
  await limits.check(ctx, user);
  const provider = await getProvider(ctx, body.provider_id, user);
  const { msgs, maxTokens } = await fit(ctx, provider, SRS_SYSTEM, "Read this document.", [{ ...body.file, data_url: null }], 1024);
  const start = performance.now();
  const base = { kind: "srs", provider_id: provider.id, model: provider.model };
  let data: Record<string, unknown> | null, usage: Usage;
  try {
    [data, usage] = await askJson(ctx, provider, msgs, { task: "srs", temperature: 0.2, maxTokens, schema: SRS_SCHEMA }, live, (d) => d !== null);
  } catch (e) {
    await limits.record(ctx, user, { ...base, success: false, error: errText(e), seconds: seconds(start) });
    throw new HttpError(502, `The model failed: ${errText(e)}`);
  }
  await limits.record(ctx, user, { ...base, success: data !== null, error: data ? "" : "No JSON in the answer", ...tokens(usage), seconds: seconds(start) });
  if (!data) throw new HttpError(502, "The model didn't answer with a screen list. Try again.");
  return { summary: data.summary ?? "", screens: data.screens ?? [], questions: data.questions ?? [] };
}
