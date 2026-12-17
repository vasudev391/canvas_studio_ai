/**
 * The strict workflow for chats that follow a kit (waterfall, each step signed off by the owner):
 * requirement → analysis (plan-ui) → screen plan → build one screen at a time → check → approve.
 * Chats without a kit never come here; they use generate() as before.
 */
import { and, desc, eq } from "drizzle-orm";
import { ownChat } from "../collab/access";
import type { Ctx } from "../context";
import { insertRow } from "../db/rows";
import { attachments, chats, messages, type Chat, type User } from "../db/schema";
import { HttpError } from "../errors";
import * as limits from "../limits";
import type { ChatMessage, Usage } from "../llm/client";
import { JSON_REPAIR, extractJson, planText, type Plan } from "../llm/prompts";
import { getProvider, type ProviderRow } from "../llm/providers";
import { SCREEN_PLAN_SYSTEM } from "../kits/prompts";
import { resolvedFor } from "../kits/service";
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

export const kitOf = (ctx: Ctx, chat: Chat) => resolvedFor(ctx, chat.kit_id!, chat.kit_version!);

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

