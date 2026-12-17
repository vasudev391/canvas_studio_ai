/** Kit chats: requirement → analysis → screen plan → build per screen → check → approve. */
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import type { ChatMessage } from "@/server/llm/client";
import { ADMIN_EMAIL, ADMIN_PW, bearer, testApp, USER_EMAIL, USER_PW, type TestApp } from "./helpers";
import { importKit, sharedKitFiles } from "./kits-helpers";
import { provider, THIRD, THIRD_PW, third } from "./studio-helpers";

export const ANALYSIS = {
  summary: "A policy list for partners.",
  from_images: "",
  screens: [{ name: "Policy list", purpose: "See policies" }, { name: "Policy detail", purpose: "One policy" }],
  approach: "List with cards.",
  questions: [{ question: "Which platform?", options: ["Mobile", "Web"] }],
};

export const SCREEN_PLAN = {
  screens: [
    { name: "Policy list", purpose: "See policies", widgets: ["NjButton", "NjChart"], patterns: ["list-page"], new_widgets: [] },
    { name: "Policy detail", purpose: "One policy", widgets: ["NjButton"], patterns: [], new_widgets: ["DateRange"] },
  ],
  new_widgets: [{ name: "DateRange", why: "pick dates", kind: "Input", tokens_used: ["primary"] }],
};

export const GOOD_SCREEN = (name = "x") =>
  `Built ${name}.\n\`\`\`html\n<!DOCTYPE html><html><head><style>body{font-family:Inter,sans-serif;color:#1A1A1A;font-size:14px;padding:16px}</style></head><body><button data-nj-widget="NjButton" style="background:#0B4EA2;color:#FFFFFF">Go</button></body></html>\n\`\`\``;
export const BAD_SCREEN = "Built.\n```html\n<!DOCTYPE html><html><head><style>h1{color:#FF0000}</style></head><body><h1>x</h1></body></html>\n```";

const sys = (m: ChatMessage[]) => String(m[0].content);
const lastUser = (m: ChatMessage[]) => String(m[m.length - 1].content);

/** A model for kit chats: plans, screen plans and screens; `screens` answers builds in turn. */
export function kitModel(o: { screenPlans?: object[]; screens?: string[]; failBuildAt?: number } = {}) {
  const calls: ChatMessage[][] = [];
  const plans = [...(o.screenPlans ?? [SCREEN_PLAN])];
  const screens = [...(o.screens ?? [])];
  let builds = 0;
  const fn = async (_p: unknown, msgs: ChatMessage[]): Promise<[string, { prompt_tokens: number; completion_tokens: number }]> => {
    calls.push(msgs);
    const usage = { prompt_tokens: 10, completion_tokens: 20 };
    const s = sys(msgs);
    if (s.includes("planning screens with a fixed design kit")) return [JSON.stringify(plans.length > 1 ? plans.shift() : plans[0]), usage];
    if (s.includes("Do not design yet")) return [JSON.stringify(ANALYSIS), usage];
    if (s.includes("using ONLY the design kit")) {
      builds++;
      if (o.failBuildAt === builds) throw new Error("model server is down");
      return [screens.length ? screens.shift()! : GOOD_SCREEN(), usage];
    }
    return ["{}", usage];
  };
  return Object.assign(fn, { calls });
}

let app: TestApp;
let admin: string;
let user: string;
let kitId: string;
beforeEach(async () => {
  app = await testApp();
  admin = await app.token(ADMIN_EMAIL, ADMIN_PW, true);
  user = await app.token(USER_EMAIL, USER_PW);
  await provider(app, admin);
  kitId = (await importKit(app, user, sharedKitFiles({ "widgets/NjChart/meta.json": JSON.stringify({ name: "NjChart", kind: "Chart" }) }))).id;
});
afterEach(() => app.close());

export async function kitChat(a: TestApp, token: string, kit: string) {
  const r = await a.client.post("/api/chats", { title: "Policies", kit_id: kit, input: "prompt" }, bearer(token));
  expect(r.status, await r.clone().text()).toBe(200);
  return r.json();
}

async function analysed(llm = kitModel()) {
  app.ctx.llm = llm as never;
  const chat = await kitChat(app, user, kitId);
  const p = await app.client.post("/api/plan-ui", { chat_id: chat.id, prompt: "Policy list for partners", files: [] }, bearer(user));
  expect(p.status, await p.clone().text()).toBe(200);
  return { chat, planId: (await p.json()).message_id as string, llm };
}

const screenPlan = (chatId: string, planId: string, token = user) =>
  app.client.post("/api/screen-plan", { chat_id: chatId, plan_message_id: planId, answers: ["Mobile"] }, bearer(token));

describe("kit chats and the screen plan", () => {
  it("starts at the requirement stage pinned to the kit's latest version", async () => {
    const chat = await kitChat(app, user, kitId);
    expect(chat).toMatchObject({ kit_id: kitId, kit_version: 1, stage: "requirement", kit_name: "NJ Core", kit_latest: 1 });
  });

  it("moves to analysis after the plan, and tells the model the kit's rules", async () => {
    const { chat, llm } = await analysed();
    expect((await (await app.client.get(`/api/chats/${chat.id}`, bearer(user))).json()).stage).toBe("analysis");
    expect(lastUser(llm.calls[0])).toContain("R1 Primary button is full width on phone.");
  });

  it("refuses the screen plan before there is an analysis plan", async () => {
    app.ctx.llm = kitModel() as never;
    const chat = await kitChat(app, user, kitId);
    expect((await screenPlan(chat.id, "nope")).status).toBe(409);
  });

  it("moves unknown widget names to new widgets with a note", async () => {
    const { chat, planId } = await analysed(kitModel({ screenPlans: [{ ...SCREEN_PLAN, screens: [{ ...SCREEN_PLAN.screens[0], widgets: ["NjButton", "NjMap"] }] }] }));
    const r = await screenPlan(chat.id, planId);
    expect(r.status, await r.clone().text()).toBe(200);
    const sp = (await r.json()).screen_plan;
    expect(sp.screens[0].widgets).toEqual(["NjButton"]);
    expect(sp.screens[0].new_widgets).toEqual(["NjMap"]);
    expect(sp.new_widgets.map((n: { name: string }) => n.name)).toContain("NjMap");
    expect(sp.problems.join()).toContain("NjMap");
    expect((await (await app.client.get(`/api/chats/${chat.id}`, bearer(user))).json()).stage).toBe("screen_plan");
  });

  it("asks again without a rejected new widget, then approves", async () => {
    const second = { screens: [SCREEN_PLAN.screens[0], { ...SCREEN_PLAN.screens[1], new_widgets: [] }], new_widgets: [] };
    const { chat, planId, llm } = await analysed(kitModel({ screenPlans: [SCREEN_PLAN, second] }));
    const sp = await (await screenPlan(chat.id, planId)).json();
    const rej = await app.client.post(`/api/screen-plan/${sp.message_id}/approve`, { new_widgets: [{ name: "DateRange", approved: false }] }, bearer(user));
    expect(rej.status, await rej.clone().text()).toBe(200);
    const again = await rej.json();
    expect(again.screen_plan.status).toBe("waiting");
    expect(lastUser(llm.calls[llm.calls.length - 1])).toContain("Do not use DateRange");
    const ok = await app.client.post(`/api/screen-plan/${again.message_id}/approve`, { new_widgets: [] }, bearer(user));
    expect((await ok.json()).screen_plan.status).toBe("approved");
    expect((await (await app.client.get(`/api/chats/${chat.id}`, bearer(user))).json()).stage).toBe("build");
  });

  it("needs a decision on every new widget", async () => {
    const { chat, planId } = await analysed();
    const sp = await (await screenPlan(chat.id, planId)).json();
    expect((await app.client.post(`/api/screen-plan/${sp.message_id}/approve`, { new_widgets: [] }, bearer(user))).status).toBe(422);
  });

  it("lets only the owner approve", async () => {
    const { chat, planId } = await analysed();
    const sp = await (await screenPlan(chat.id, planId)).json();
    await third(app);
    const other = await app.token(THIRD, THIRD_PW);
    await app.client.post(`/api/chats/${chat.id}/shares`, { email: THIRD, permission: "comment" }, bearer(user));
    const r = await app.client.post(`/api/screen-plan/${sp.message_id}/approve`, { new_widgets: [{ name: "DateRange", approved: true }] }, bearer(other));
    expect(r.status).toBe(404);
  });

  it("refuses screen-plan routes on a chat without a kit", async () => {
    app.ctx.llm = kitModel() as never;
    const r = await app.client.post("/api/chats", { title: "Quick", input: "prompt" }, bearer(user));
    expect((await screenPlan((await r.json()).id, "x")).status).toBe(409);
  });

  it("refuses the old one-file build on a kit chat", async () => {
    const { chat } = await analysed();
    const r = await app.client.post("/api/generate-ui", { chat_id: chat.id, prompt: "build", files: [] }, bearer(user));
    expect(r.status).toBe(409);
  });
});
