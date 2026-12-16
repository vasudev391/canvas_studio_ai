/** Planning, generation and SRS reading: the calls that go to the model. */
import { mkdirSync, readFileSync, existsSync, writeFileSync } from "node:fs";
import path from "node:path";
import { count, desc, eq } from "drizzle-orm";
import { ownChat } from "../collab/access";
import type { Ctx } from "../context";
import { attachments, chats, designProfiles, messages, projects, revisions, styles, usagePlans, type Chat, type User } from "../db/schema";
import { HttpError } from "../errors";
import * as htmlFiles from "../files/html";
import * as limits from "../limits";
import type { ChatMessage, ContentPart, Usage } from "../llm/client";
import { PLAN_SYSTEM, SRS_SYSTEM, cleanPlan, extractHtml, extractJson, planText, systemPrompt, type Plan } from "../llm/prompts";
import { getProvider, type ProviderRow } from "../llm/providers";
import { revisionJson } from "./json";
import type { FileInput } from "./schemas";

const DOC_CHARS = 60000;

const label = (n: number) => (n < 26 ? String.fromCharCode(65 + n) : `R${n + 1}`);
const errText = (e: unknown) => (e instanceof Error ? e.message : String(e));
const tokens = (u: Usage) => ({ prompt_tokens: Number(u.prompt_tokens ?? 0), completion_tokens: Number(u.completion_tokens ?? 0) });
const seconds = (start: number) => (performance.now() - start) / 1000;

async function maxUploadBytes(ctx: Ctx): Promise<number> {
  const [plan] = await ctx.db.select().from(usagePlans).where(eq(usagePlans.is_default, true));
  return (plan?.max_upload_mb ?? 25) * 1024 * 1024;
}

async function saveFiles(ctx: Ctx, user: User, messageId: string, files: FileInput[]): Promise<void> {
  const max = await maxUploadBytes(ctx);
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

/** The user turn: text plus documents, and screenshots when the model reads images. */
function content(text: string, files: FileInput[], vision: boolean): string | ContentPart[] {
  for (const f of files) if (f.text) text += `\n\n--- ${f.name} ---\n${f.text.slice(0, DOC_CHARS)}`;
  const images = files.filter((f) => f.data_url && f.mime.startsWith("image/"));
  if (vision && images.length) {
    return [{ type: "text", text }, ...images.map((f) => ({ type: "image_url" as const, image_url: { url: f.data_url! } }))];
  }
  return text;
}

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
  const [m] = await ctx.db.insert(messages).values({ ...values, created_at: ctx.now() }).returning();
  return m;
}

const touch = (ctx: Ctx, chat: Chat) => ctx.db.update(chats).set({ updated_at: ctx.now() }).where(eq(chats.id, chat.id));

/**
 * Reads the request, documents and screenshots and answers with a plan and questions.
 * Builds nothing; the owner approves through generate().
 */
export async function plan(ctx: Ctx, user: User, body: { chat_id: string; prompt: string; provider_id?: string | null; files: FileInput[] }) {
  const chat = await ownChat(ctx, user, body.chat_id);
  await limits.check(ctx, user); // no point planning what can't be built
  const provider = await getProvider(ctx, body.provider_id, user);
  const [, projectName] = await reference(ctx, chat);
  const vision = Boolean(settingsOf(provider).vision);
  let text = `Request: ${body.prompt}`;
  if (projectName) text += `\nThe screens must follow the reference "${projectName}".`;
  const msgs: ChatMessage[] = [
    { role: "system", content: PLAN_SYSTEM },
    { role: "user", content: content(text, body.files, vision) },
  ];
  const userMsg = await addMessage(ctx, { chat_id: chat.id, sender: "user", text: body.prompt });
  await saveFiles(ctx, user, userMsg.id, body.files);

  const start = performance.now();
  const base = { kind: "plan", provider_id: provider.id, model: provider.model, chat_id: chat.id };
  let answer: string, usage: Usage;
  try {
    [answer, usage] = await ctx.llm(provider, msgs, temperature(provider, "questions", 0.2));
  } catch (e) {
    await addMessage(ctx, { chat_id: chat.id, sender: "ai", text: `The model failed: ${errText(e)}`, error: errText(e).slice(0, 2000) });
    await limits.record(ctx, user, { ...base, success: false, error: errText(e), seconds: seconds(start) });
    throw new HttpError(502, `The model failed: ${errText(e)}`);
  }
  const took = seconds(start);
  const data = extractJson(answer);
  if (!data || !(data.summary || data.questions)) {
    const msg = "The model didn't send a plan. Try again, or turn off Plan first.";
    await addMessage(ctx, { chat_id: chat.id, sender: "ai", text: msg, error: "no plan" });
    await limits.record(ctx, user, { ...base, success: false, error: "No JSON plan", seconds: took, ...tokens(usage) });
    throw new HttpError(502, msg);
  }
  const planned: Plan = { ...cleanPlan(data), user_message_id: userMsg.id };
  const ai = await addMessage(ctx, { chat_id: chat.id, sender: "ai", text: planned.summary, plan_json: { ...planned } });
  await touch(ctx, chat);
  await limits.record(ctx, user, { ...base, success: true, seconds: took, ...tokens(usage) });
  const n = body.files.length;
  return { message_id: ai.id, plan: planned, steps: n ? [`Read ${n} file${n === 1 ? "" : "s"}`] : [] };
}

export async function generate(
  ctx: Ctx,
  user: User,
  body: { chat_id: string; prompt: string; provider_id?: string | null; files: FileInput[]; plan_message_id?: string | null; answers: string[] },
) {
  const chat = await ownChat(ctx, user, body.chat_id);
  await limits.check(ctx, user);
  const provider = await getProvider(ctx, body.provider_id, user);
  const [profile, projectName] = await reference(ctx, chat);
  const vision = Boolean(settingsOf(provider).vision);

  let files = body.files;
  let text = body.prompt;
  let planMsg: typeof messages.$inferSelect | undefined;
  if (body.plan_message_id) {
    [planMsg] = await ctx.db.select().from(messages).where(eq(messages.id, body.plan_message_id));
    if (!planMsg || planMsg.chat_id !== chat.id || !planMsg.plan_json) throw new HttpError(404, "That plan wasn't found.");
    const p = planMsg.plan_json as unknown as Plan;
    if (p.status === "approved") throw new HttpError(409, "This plan was already built.");
    const agreed = { ...p, answers: body.answers.map((a) => a.slice(0, 500)) };
    const [original] = await ctx.db.select().from(messages).where(eq(messages.id, agreed.user_message_id ?? ""));
    files = original ? await storedFiles(ctx, original.id) : [];
    text = [original?.text ?? "", planText(agreed), body.prompt].filter((x) => x.trim()).join("\n\n");
    planMsg.plan_json = { ...agreed, status: "approved" };
    await ctx.db.update(messages).set({ plan_json: planMsg.plan_json }).where(eq(messages.id, planMsg.id));
  }

  const [previous] = await ctx.db
    .select()
    .from(revisions)
    .where(eq(revisions.chat_id, chat.id))
    .orderBy(desc(revisions.created_at), desc(revisions.id))
    .limit(1);
  if (previous) text = `Current prototype (change it as asked, keep the rest):\n\`\`\`html\n${htmlFiles.read(previous)}\n\`\`\`\n\n${text}`;
  const msgs: ChatMessage[] = [
    { role: "system", content: systemPrompt(profile, projectName) },
    { role: "user", content: content(text, files, vision) },
  ];

  const shown = body.prompt.trim() || (planMsg ? "Approved the plan. Build it." : "");
  const userMsg = await addMessage(ctx, { chat_id: chat.id, sender: "user", text: shown });
  if (!planMsg) await saveFiles(ctx, user, userMsg.id, body.files);

  const start = performance.now();
  const base = { kind: "generate", provider_id: provider.id, model: provider.model, chat_id: chat.id };
  let answer: string, usage: Usage;
  try {
    [answer, usage] = await ctx.llm(provider, msgs, temperature(provider, "html", 0.15));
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
    [revision] = await ctx.db
      .insert(revisions)
      .values({
        ...file,
        chat_id: chat.id,
        label: label(Number(n)),
        note: (note || shown || "Built from the plan").slice(0, 255),
        model: provider.model,
        seconds: Math.round(took * 10) / 10,
        created_by: user.id,
        created_at: ctx.now(),
      })
      .returning();
  }
  const reply = note || (html ? "Done." : answer.slice(0, 2000));
  await addMessage(ctx, { chat_id: chat.id, sender: "ai", text: reply, revision_id: revision?.label ?? null, error: html ? "" : "no html" });
  await touch(ctx, chat);
  await limits.record(ctx, user, { ...base, success: Boolean(html), error: html ? "" : "No HTML in the answer", seconds: took, ...tokens(usage) });
  return { reply, revision: revision ? revisionJson(revision) : null };
}

export async function analyze(ctx: Ctx, user: User, body: { provider_id?: string | null; file: FileInput }) {
  await limits.check(ctx, user);
  const provider = await getProvider(ctx, body.provider_id, user);
  const msgs: ChatMessage[] = [
    { role: "system", content: SRS_SYSTEM },
    { role: "user", content: `--- ${body.file.name} ---\n${(body.file.text ?? "").slice(0, DOC_CHARS)}` },
  ];
  const start = performance.now();
  const base = { kind: "srs", provider_id: provider.id, model: provider.model };
  let answer: string, usage: Usage;
  try {
    [answer, usage] = await ctx.llm(provider, msgs, 0.2);
  } catch (e) {
    await limits.record(ctx, user, { ...base, success: false, error: errText(e), seconds: seconds(start) });
    throw new HttpError(502, `The model failed: ${errText(e)}`);
  }
  const data = extractJson(answer);
  await limits.record(ctx, user, { ...base, success: data !== null, error: data ? "" : "No JSON in the answer", ...tokens(usage), seconds: seconds(start) });
  if (!data) throw new HttpError(502, "The model didn't answer with a screen list. Try again.");
  return { summary: data.summary ?? "", screens: data.screens ?? [], questions: data.questions ?? [] };
}

