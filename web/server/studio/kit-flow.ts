/**
 * The strict workflow for chats that follow a kit (waterfall, each step signed off by the owner):
 * requirement → analysis (plan-ui) → screen plan → build one screen at a time → check → approve.
 * Chats without a kit never come here; they use generate() as before.
 */
import { and, count, desc, eq, isNotNull } from "drizzle-orm";
import { chatAccess, ownChat } from "../collab/access";
import type { Ctx } from "../context";
import { insertRow } from "../db/rows";
import { attachments, chats, kits, messages, revisions, type Chat, type User } from "../db/schema";
import * as htmlFiles from "../files/html";
import { HttpError } from "../errors";
import * as limits from "../limits";
import type { ChatMessage, Usage } from "../llm/client";
import { CONTINUE, JSON_REPAIR, extractHtml, extractJson, planText, type Plan } from "../llm/prompts";
import { getProvider, type ProviderRow } from "../llm/providers";
import { checkHtml, reportOk, type Report } from "../kits/checker";
import { addReset, inlineFonts, stripAdded } from "../kits/fonts";
import { buildScreenPrompt, estimateTokens } from "../kits/prompt-build";
import { SCREEN_PLAN_SYSTEM, repairPrompt } from "../kits/prompts";
import { fileReader, latestLayers, resolvedFor } from "../kits/service";
import { checkHtml as structureProblems } from "./checks";
import { revisionJson } from "./json";
import type { NewWidget, ResolvedKit, ScreenPlan, ScreenPlanItem } from "../kits/types";

type Message = typeof messages.$inferSelect;
const errText = (e: unknown) => (e instanceof Error ? e.message : String(e));
const s = (v: unknown, n = 300) => String(v ?? "").slice(0, n);
const strings = (v: unknown, max = 40) => (Array.isArray(v) ? v.map((x) => s(x, 120)).filter(Boolean).slice(0, max) : []);

/** The owner's kit chat, else 404 (not theirs) or 409 (no kit). */
export async function ownKitChat(ctx: Ctx, user: Pick<User, "id">, chatId: string): Promise<Chat> {
  const chat = await ownChat(ctx, user, chatId);
  if (!chat.kit_id || !chat.kit_version) throw new HttpError(409, "This chat has no kit.");
  return chat;
}

export const kitOf = (ctx: Ctx, chat: Chat) => resolvedFor(ctx, chat.kit_id!, chat.kit_version!, chat.kit_layers);

const setStage = (ctx: Ctx, chat: Chat, stage: string) => ctx.db.update(chats).set({ stage, updated_at: ctx.now() }).where(eq(chats.id, chat.id));

/** The original request, its documents, and the agreed analysis plan with answers. */
export async function requirementText(ctx: Ctx, planMsg: Message): Promise<{ requirement: string; answers: string }> {
  const plan = planMsg.plan_json as unknown as Plan;
  const [original] = plan.user_message_id ? await ctx.db.select().from(messages).where(eq(messages.id, plan.user_message_id)) : [];
  let requirement = original?.text ?? "";
  if (original) {
    for (const a of await ctx.db.select().from(attachments).where(eq(attachments.message_id, original.id))) {
      if (a.text_excerpt) requirement += `\n\n--- ${a.file_name} ---\n${a.text_excerpt.slice(0, 20000)}`;
    }
  }
  const agreed = planText(plan);
  return { requirement: `${requirement}\n\n${agreed}`.trim(), answers: (plan.answers ?? []).join("\n") };
}

/** Keeps only kit widget names on each screen; anything else becomes a new widget to approve. */
export function cleanScreenPlan(data: Record<string, unknown>, kit: ResolvedKit): ScreenPlan {
  const known = new Set(kit.widgets.map((w) => w.name));
  const patterns = new Set(kit.patterns.map((p) => p.name));
  const problems: string[] = [];
  const proposed = new Map<string, NewWidget>();
  for (const n of Array.isArray(data.new_widgets) ? data.new_widgets : []) {
    const o = (n ?? {}) as Record<string, unknown>;
    const name = s(o.name, 80);
    if (!name || known.has(name)) continue;
    proposed.set(name, { name, why: s(o.why), kind: s(o.kind, 40) || "Widget", tokens_used: strings(o.tokens_used), status: "waiting" });
  }
  const screens: ScreenPlanItem[] = [];
  const seen = new Set<string>();
  for (const raw of Array.isArray(data.screens) ? data.screens.slice(0, 12) : []) {
    const o = (raw ?? {}) as Record<string, unknown>;
    const name = s(o.name, 120).trim();
    if (!name || seen.has(name)) continue;
    seen.add(name);
    const widgets: string[] = [];
    const extra = new Set(strings(o.new_widgets));
    for (const w of strings(o.widgets)) {
      if (known.has(w)) widgets.push(w);
      else {
        extra.add(w);
        problems.push(`${name}: ${w} is not in the kit, so it is listed as a new widget.`);
      }
    }
    for (const w of extra) if (!proposed.has(w)) proposed.set(w, { name: w, why: "", kind: "Widget", tokens_used: [], status: "waiting" });
    const ps = strings(o.patterns).filter((p) => patterns.has(p));
    screens.push({ name, purpose: s(o.purpose), widgets, patterns: ps, new_widgets: [...extra] });
  }
  const used = new Set(screens.flatMap((x) => x.new_widgets));
  return { screens, new_widgets: [...proposed.values()].filter((n) => used.has(n.name)), status: "waiting", problems };
}

async function askScreenPlan(ctx: Ctx, user: User, chat: Chat, provider: ProviderRow, planMsg: Message, avoid: string[]): Promise<ScreenPlan> {
  const kit = await kitOf(ctx, chat);
  const { requirement, answers } = await requirementText(ctx, planMsg);
  const kitText =
    `Kit widgets:\n${kit.widgets.map((w) => `- ${w.name} (${w.kind})${w.when_to_use ? `: ${w.when_to_use}` : ""}`).join("\n") || "(none)"}\n\n` +
    `Kit patterns:\n${kit.patterns.map((p) => `- ${p.name}: ${p.description} (${p.widgets.join(", ")})`).join("\n") || "(none)"}\n\n` +
    `Kit rules:\n${kit.rules.map((r) => `${r.id} ${r.text}`).join("\n") || "(none)"}`;
  let text = `${requirement}\n\nAnswers:\n${answers || "(none)"}\n\n${kitText}`;
  if (avoid.length) text += `\n\nDo not use ${avoid.join(", ")}: the owner rejected ${avoid.length === 1 ? "it" : "them"}. Use kit widgets instead.`;
  const msgs: ChatMessage[] = [
    { role: "system", content: SCREEN_PLAN_SYSTEM },
    { role: "user", content: text },
  ];
  const start = performance.now();
  const base = { kind: "plan", provider_id: provider.id, model: provider.model, chat_id: chat.id };
  let answer: string, usage: Usage;
  try {
    [answer, usage] = await ctx.llm(provider, [...msgs], { task: "plan" });
    let data = extractJson(answer);
    if (!data) {
      msgs.push({ role: "assistant", content: answer }, { role: "user", content: JSON_REPAIR });
      [answer, usage] = await ctx.llm(provider, [...msgs], { task: "plan" });
      data = extractJson(answer);
    }
    if (!data) throw new Error("The model didn't send a screen plan.");
    const plan = cleanScreenPlan(data, kit);
    if (!plan.screens.length) throw new Error("The screen plan has no screens.");
    await limits.record(ctx, user, { ...base, success: true, seconds: (performance.now() - start) / 1000, prompt_tokens: Number(usage.prompt_tokens ?? 0), completion_tokens: Number(usage.completion_tokens ?? 0) });
    return plan;
  } catch (e) {
    await limits.record(ctx, user, { ...base, success: false, error: errText(e), seconds: (performance.now() - start) / 1000 });
    throw new HttpError(502, `The model failed: ${errText(e)}`);
  }
}

async function saveScreenPlan(ctx: Ctx, chat: Chat, plan: ScreenPlan, analysisId: string) {
  const n = plan.screens.length;
  const text = `Screen plan: ${n} screen${n === 1 ? "" : "s"}` + (plan.new_widgets.length ? `, ${plan.new_widgets.length} new widget${plan.new_widgets.length === 1 ? "" : "s"} to approve.` : ".");
  const m = await insertRow(ctx.db, messages, {
    chat_id: chat.id,
    sender: "ai",
    text,
    screen_plan_json: { ...plan, analysis_message_id: analysisId } as unknown as Record<string, unknown>,
    created_at: ctx.now(),
  });
  await setStage(ctx, chat, "screen_plan");
  return { message_id: m.id, screen_plan: plan };
}

/** Approves the analysis plan (with answers) and asks the model for the screen plan. */
export async function screenPlan(ctx: Ctx, user: User, body: { chat_id: string; plan_message_id: string; answers: string[]; provider_id?: string | null }) {
  const chat = await ownKitChat(ctx, user, body.chat_id);
  if (!["analysis", "screen_plan"].includes(chat.stage)) throw new HttpError(409, "Make and approve the analysis plan first.");
  const [planMsg] = await ctx.db.select().from(messages).where(and(eq(messages.id, body.plan_message_id), eq(messages.chat_id, chat.id)));
  if (!planMsg?.plan_json) throw new HttpError(409, "Make and approve the analysis plan first.");
  const provider = await getProvider(ctx, body.provider_id, user);
  const agreed = { ...(planMsg.plan_json as Record<string, unknown>), status: "approved", answers: body.answers.map((a) => a.slice(0, 500)) };
  await ctx.db.update(messages).set({ plan_json: agreed }).where(eq(messages.id, planMsg.id));
  planMsg.plan_json = agreed;
  const plan = await askScreenPlan(ctx, user, chat, provider, planMsg, []);
  return saveScreenPlan(ctx, chat, plan, planMsg.id);
}

/** The latest screen plan message of a chat. */
export async function currentScreenPlan(ctx: Ctx, chat: Chat): Promise<{ msg: Message; plan: ScreenPlan } | null> {
  const rows = await ctx.db.select().from(messages).where(eq(messages.chat_id, chat.id)).orderBy(desc(messages.created_at), desc(messages.id));
  const m = rows.find((r) => r.screen_plan_json);
  return m ? { msg: m, plan: m.screen_plan_json as unknown as ScreenPlan } : null;
}

/** Owner's decision on each new widget. A rejection asks the model again without it. */
export async function approveScreenPlan(ctx: Ctx, user: User, messageId: string, body: { new_widgets: { name: string; approved: boolean }[]; provider_id?: string | null }) {
  const [msg] = await ctx.db.select().from(messages).where(eq(messages.id, messageId));
  if (!msg?.screen_plan_json) throw new HttpError(404, "That screen plan wasn't found.");
  const chat = await ownKitChat(ctx, user, msg.chat_id);
  const plan = msg.screen_plan_json as unknown as ScreenPlan & { analysis_message_id?: string };
  if (plan.status !== "waiting") throw new HttpError(409, "This screen plan was already decided.");
  const decided = new Map(body.new_widgets.map((d) => [d.name, d.approved]));
  const missing = plan.new_widgets.filter((n) => n.status !== "approved" && !decided.has(n.name)).map((n) => n.name);
  if (missing.length) throw new HttpError(422, `Approve or reject each new widget: ${missing.join(", ")}.`);
  const rejected = plan.new_widgets.filter((n) => decided.get(n.name) === false).map((n) => n.name);
  const next: ScreenPlan = {
    ...plan,
    new_widgets: plan.new_widgets.map((n) => ({ ...n, status: n.status === "approved" || decided.get(n.name) ? "approved" : "rejected" })),
    status: rejected.length ? "waiting" : "approved",
  };
  if (rejected.length) {
    await ctx.db.update(messages).set({ screen_plan_json: { ...next, status: "replaced" } as unknown as Record<string, unknown> }).where(eq(messages.id, msg.id));
    const [analysis] = await ctx.db.select().from(messages).where(eq(messages.id, plan.analysis_message_id ?? ""));
    if (!analysis) throw new HttpError(409, "The analysis plan for this screen plan is gone.");
    const provider = await getProvider(ctx, body.provider_id, user);
    const earlier = plan.new_widgets.filter((n) => n.status === "rejected").map((n) => n.name);
    const again = await askScreenPlan(ctx, user, chat, provider, analysis, [...new Set([...earlier, ...rejected])]);
    // Widgets the owner already approved stay approved; the new plan still waits for the owner's OK.
    again.new_widgets = again.new_widgets.map((n) => (decided.get(n.name) ? { ...n, status: "approved" } : n));
    return saveScreenPlan(ctx, chat, again, analysis.id);
  }
  await ctx.db.update(messages).set({ screen_plan_json: next as unknown as Record<string, unknown> }).where(eq(messages.id, msg.id));
  await setStage(ctx, chat, "build");
  return { message_id: msg.id, screen_plan: next };
}


// ---------- Build one screen ----------

const label = (n: number) => (n < 26 ? String.fromCharCode(65 + n) : `R${n + 1}`);
const MAX_REPAIRS = 2;

/** The kit checker plus the page-structure checks every build gets (cut off, outside files). */
function fullReport(html: string | null, kit: ResolvedKit, approvedNew: string[]): Report {
  if (!html) return [{ check: "document", status: "fail", detail: "There is no HTML document in the answer, or it is cut off before it ends.", where: "" }];
  const doc = structureProblems(html).filter((p) => !p.startsWith("It loads files"));
  return [...checkHtml(html, kit, approvedNew), ...doc.map((d) => ({ check: "document" as const, status: "fail" as const, detail: d, where: "" }))];
}

/** One call; an answer cut off by the output limit is continued once. */
async function askHtml(ctx: Ctx, provider: ProviderRow, msgs: ChatMessage[], maxTokens: number): Promise<[string, Usage]> {
  let [answer, usage] = await ctx.llm(provider, [...msgs], { task: "build", maxTokens });
  if (usage.finish_reason === "length") {
    const [more, u] = await ctx.llm(provider, [...msgs, { role: "assistant", content: answer }, { role: "user", content: CONTINUE }], { task: "build", maxTokens });
    answer += more.replace(/^\s*```(?:html)?\s*\n/i, "");
    usage = { prompt_tokens: Number(usage.prompt_tokens ?? 0) + Number(u.prompt_tokens ?? 0), completion_tokens: Number(usage.completion_tokens ?? 0) + Number(u.completion_tokens ?? 0) };
  }
  return [answer, usage];
}

/**
 * Builds (or changes) one screen of the approved screen plan. The answer is checked against
 * the kit; failures go back to the model at most twice. The build counts once against the
 * user's limit; repairs are recorded but not counted.
 */
export async function buildScreen(ctx: Ctx, user: User, chatId: string, body: { screen: string; change: string; provider_id?: string | null }) {
  const chat = await ownKitChat(ctx, user, chatId);
  if (!["build", "check", "approved"].includes(chat.stage)) throw new HttpError(409, "Approve the screen plan first.");
  const current = await currentScreenPlan(ctx, chat);
  if (!current || current.plan.status !== "approved") throw new HttpError(409, "Approve the screen plan first.");
  const screen = current.plan.screens.find((x) => x.name === body.screen);
  if (!screen) throw new HttpError(422, `"${body.screen}" is not a screen in the approved plan.`);
  await limits.check(ctx, user);
  const provider = await getProvider(ctx, body.provider_id, user);
  const kit = await kitOf(ctx, chat);
  const read = await fileReader(ctx, kit);
  const [analysis] = await ctx.db.select().from(messages).where(eq(messages.id, (current.plan as ScreenPlan & { analysis_message_id?: string }).analysis_message_id ?? ""));
  const { requirement, answers } = analysis ? await requirementText(ctx, analysis) : { requirement: "", answers: "" };
  const [previous] = await ctx.db
    .select()
    .from(revisions)
    .where(and(eq(revisions.chat_id, chat.id), eq(revisions.screen, screen.name)))
    .orderBy(desc(revisions.created_at), desc(revisions.id))
    .limit(1);
  const settings = (provider.settings_json ?? {}) as Record<string, unknown>;
  const window = (await ctx.llmContext?.(provider)) ?? (Number(settings.context_tokens) || 32000);
  const msgs = buildScreenPrompt({
    kit,
    readFile: (rel) => read(rel)?.toString("utf8") ?? null,
    screen,
    newWidgets: current.plan.new_widgets,
    requirement,
    answers,
    previousHtml: previous && body.change.trim() ? stripAdded(htmlFiles.read(previous) ?? "") : undefined,
    change: body.change.trim() || undefined,
    contextTokens: window,
  });
  const maxTokens = Math.max(1024, Math.min(Number(settings.max_output_tokens) || 8192, window - estimateTokens(msgs.map((m) => String(m.content)).join("")) - 512));
  const approvedNew = current.plan.new_widgets.filter((n) => n.status === "approved").map((n) => n.name);
  const shown = body.change.trim() || `Build ${screen.name}`;
  await insertRow(ctx.db, messages, { chat_id: chat.id, sender: "user", text: shown, created_at: ctx.now() });

  const start = performance.now();
  const base = { provider_id: provider.id, model: provider.model, chat_id: chat.id };
  let answer: string, usage: Usage;
  let report: Report;
  let html: string | null;
  let repairs = 0;
  let noRoom = false;
  try {
    [answer, usage] = await askHtml(ctx, provider, msgs, maxTokens);
    [html] = extractHtml(answer);
    report = fullReport(html, kit, approvedNew);
    while (!reportOk(report) && repairs < MAX_REPAIRS) {
      const fix = repairPrompt(report, kit);
      // Each repair carries the last answer: stop when the next call would not fit the context.
      const room = window - estimateTokens([...msgs, { content: answer }, fix].map((m) => String(m.content)).join("")) - 512;
      if (room < 1024) {
        noRoom = true;
        break;
      }
      repairs++;
      msgs.push({ role: "assistant", content: answer }, fix);
      const t = performance.now();
      try {
        [answer, usage] = await askHtml(ctx, provider, msgs, Math.min(maxTokens, room));
      } catch (e) {
        await limits.record(ctx, user, { ...base, kind: "repair", success: false, error: errText(e), seconds: (performance.now() - t) / 1000 });
        throw e;
      }
      await limits.record(ctx, user, { ...base, kind: "repair", success: true, seconds: (performance.now() - t) / 1000, prompt_tokens: Number(usage.prompt_tokens ?? 0), completion_tokens: Number(usage.completion_tokens ?? 0) });
      const [better] = extractHtml(answer);
      if (better) html = better;
      report = fullReport(html, kit, approvedNew);
    }
  } catch (e) {
    await insertRow(ctx.db, messages, { chat_id: chat.id, sender: "ai", text: `The model failed: ${errText(e)}`, error: errText(e).slice(0, 2000), created_at: ctx.now() });
    await limits.record(ctx, user, { ...base, kind: "generate", success: false, error: errText(e), seconds: (performance.now() - start) / 1000 });
    throw new HttpError(502, `The model failed: ${errText(e)}`);
  }
  const took = (performance.now() - start) / 1000;
  const [, note] = extractHtml(answer);
  const ok = reportOk(report);
  let revision: typeof revisions.$inferSelect | undefined;
  if (html) {
    const final = addReset(ok ? inlineFonts(html, kit, read) : html, kit);
    const [{ n }] = await ctx.db.select({ n: count() }).from(revisions).where(and(eq(revisions.chat_id, chat.id), eq(revisions.screen, screen.name)));
    const file = htmlFiles.save(ctx.settings, chat, final);
    revision = await insertRow(ctx.db, revisions, {
      ...file,
      chat_id: chat.id,
      label: label(Number(n)),
      note: (note || shown).slice(0, 255),
      model: provider.model,
      seconds: Math.round(took * 10) / 10,
      screen: screen.name,
      report_json: report as unknown as Record<string, unknown>[],
      rules_ok: ok,
      created_by: user.id,
      created_at: ctx.now(),
    });
  }
  const fails = report.filter((c) => c.status === "fail");
  const reply = !html
    ? "The model didn't send an HTML page. Try again."
    : ok
      ? `${screen.name} ${revision!.label} is ready${repairs ? ` (fixed after ${repairs} repair${repairs === 1 ? "" : "s"})` : ""}. Every value is from the kit.`
      : `${screen.name} ${revision!.label} failed the kit rules after ${repairs} repair${repairs === 1 ? "" : "s"}${noRoom ? " (the next repair would not fit the model's context)" : ""}: ${fails.slice(0, 3).map((f) => f.detail).join("; ")}. Ask for a change to fix it.`;
  await insertRow(ctx.db, messages, { chat_id: chat.id, sender: "ai", text: reply, revision_id: revision?.id ?? null, error: html ? "" : "no html", created_at: ctx.now() });
  await setStage(ctx, chat, "check");
  await limits.record(ctx, user, { ...base, kind: "generate", success: Boolean(html), error: html ? "" : "No HTML in the answer", seconds: took });
  return { reply, revision: revision ? revisionJson(revision) : null };
}

type Revision = typeof revisions.$inferSelect;

async function revisionOf(ctx: Ctx, revisionId: string): Promise<Revision> {
  const [rev] = await ctx.db.select().from(revisions).where(eq(revisions.id, revisionId));
  if (!rev || !rev.screen) throw new HttpError(404, "That screen wasn't found.");
  return rev;
}

async function recheck(ctx: Ctx, chat: Chat, rev: Revision, kit: ResolvedKit): Promise<{ report: Report; rules_ok: boolean }> {
  const current = await currentScreenPlan(ctx, chat);
  const approvedNew = (current?.plan.new_widgets ?? []).filter((n) => n.status === "approved").map((n) => n.name);
  const html = htmlFiles.read(rev);
  const report = fullReport(html === null ? null : stripAdded(html), kit, approvedNew);
  return { report, rules_ok: reportOk(report) };
}

/** Runs the checker again on one screen version, against the chat's pinned kit. Anyone who can see the chat may; only the owner's call is saved. */
export async function checkRevision(ctx: Ctx, user: User, revisionId: string) {
  const rev = await revisionOf(ctx, revisionId);
  let chat: Chat, perm: string;
  try {
    [chat, perm] = await chatAccess(ctx, user, rev.chat_id);
  } catch {
    throw new HttpError(404, "That screen wasn't found.");
  }
  if (!chat.kit_id || !chat.kit_version) throw new HttpError(409, "This chat has no kit.");
  const out = await recheck(ctx, chat, rev, await kitOf(ctx, chat));
  if (perm === "owner") await ctx.db.update(revisions).set({ report_json: out.report as unknown as Record<string, unknown>[], rules_ok: out.rules_ok }).where(eq(revisions.id, rev.id));
  return out;
}

/** The owner signs off one screen version. One approved version per screen; the chat is approved once every planned screen has one. */
export async function approveRevision(ctx: Ctx, user: User, revisionId: string) {
  const rev = await revisionOf(ctx, revisionId);
  let chat: Chat;
  try {
    chat = await ownKitChat(ctx, user, rev.chat_id);
  } catch (e) {
    if (e instanceof HttpError && e.status === 409) throw e;
    throw new HttpError(404, "That screen wasn't found.");
  }
  // Checked again against the kit the chat follows now: it may have moved since this version was built.
  const out = await recheck(ctx, chat, rev, await kitOf(ctx, chat));
  await ctx.db.update(revisions).set({ report_json: out.report as unknown as Record<string, unknown>[], rules_ok: out.rules_ok }).where(eq(revisions.id, rev.id));
  if (!out.rules_ok) throw new HttpError(422, "This screen failed the rules and can't be approved.");
  const now = ctx.now();
  await ctx.db.update(revisions).set({ approved_at: null }).where(and(eq(revisions.chat_id, chat.id), eq(revisions.screen, rev.screen!)));
  await ctx.db.update(revisions).set({ approved_at: now }).where(eq(revisions.id, rev.id));
  const current = await currentScreenPlan(ctx, chat);
  const approved = await ctx.db.select({ screen: revisions.screen }).from(revisions).where(and(eq(revisions.chat_id, chat.id), isNotNull(revisions.approved_at)));
  const done = new Set(approved.map((a) => a.screen));
  if (current && current.plan.screens.every((x) => done.has(x.name))) await setStage(ctx, chat, "approved");
  const [fresh] = await ctx.db.select().from(revisions).where(eq(revisions.id, rev.id));
  return revisionJson(fresh);
}

/** Pins the chat to its kit's newest version and re-checks the latest version of each screen against it. */
export async function moveToLatest(ctx: Ctx, user: User, chatId: string) {
  const chat = await ownKitChat(ctx, user, chatId);
  const [k] = await ctx.db.select().from(kits).where(eq(kits.id, chat.kit_id!));
  if (!k || k.deleted_at) throw new HttpError(409, "This kit was deleted, so there is no newer version.");
  const layers = await latestLayers(ctx, k.id);
  await ctx.db.update(chats).set({ kit_version: k.latest_version, kit_layers: layers, updated_at: ctx.now() }).where(eq(chats.id, chat.id));
  const moved = { ...chat, kit_version: k.latest_version, kit_layers: layers };
  const kit = await kitOf(ctx, moved);
  const all = await ctx.db.select().from(revisions).where(eq(revisions.chat_id, chat.id)).orderBy(desc(revisions.created_at), desc(revisions.id));
  const latest = new Map<string, Revision>();
  for (const r of all) if (r.screen && !latest.has(r.screen)) latest.set(r.screen, r);
  const current = await currentScreenPlan(ctx, chat);
  const order = (current?.plan.screens ?? []).map((x) => x.name);
  const screens = [];
  for (const name of [...order, ...[...latest.keys()].filter((n) => !order.includes(n))]) {
    const r = latest.get(name);
    if (!r) continue;
    const out = await recheck(ctx, moved, r, kit);
    await ctx.db.update(revisions).set({ report_json: out.report as unknown as Record<string, unknown>[], rules_ok: out.rules_ok }).where(eq(revisions.id, r.id));
    screens.push({ screen: name, revision_id: r.id, ...out });
  }
  // A signed-off version that fails the new kit is no longer signed off.
  let unapproved = 0;
  for (const r of all.filter((x) => x.approved_at)) {
    const out = await recheck(ctx, moved, r, kit);
    await ctx.db.update(revisions).set({ report_json: out.report as unknown as Record<string, unknown>[], rules_ok: out.rules_ok, ...(out.rules_ok ? {} : { approved_at: null }) }).where(eq(revisions.id, r.id));
    if (!out.rules_ok) unapproved++;
  }
  if (unapproved && chat.stage === "approved") await setStage(ctx, chat, "check");
  return { kit_version: k.latest_version, screens, unapproved };
}
