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

/** A kit chat whose screen plan is approved (DateRange approved), ready to build. */
async function readyToBuild(llm: ReturnType<typeof kitModel>) {
  const { chat, planId } = await analysed(llm);
  const sp = await (await screenPlan(chat.id, planId)).json();
  const ok = await app.client.post(`/api/screen-plan/${sp.message_id}/approve`, { new_widgets: [{ name: "DateRange", approved: true }] }, bearer(user));
  expect(ok.status, await ok.clone().text()).toBe(200);
  return chat as { id: string };
}

const build = (chatId: string, screen: string, change = "") => app.client.post(`/api/chats/${chatId}/screens/build`, { screen, change }, bearer(user));

describe("building one screen at a time", () => {
  it("builds a clean screen in one call, with its report and the kit font inlined", async () => {
    const llm = kitModel();
    const chat = await readyToBuild(llm);
    const before = llm.calls.length;
    const r = await build(chat.id, "Policy list");
    expect(r.status, await r.clone().text()).toBe(200);
    const { revision } = await r.json();
    expect(llm.calls.length - before).toBe(1);
    expect(revision).toMatchObject({ id: "A", screen: "Policy list", rules_ok: true, approved: false });
    expect(revision.report.every((c: { status: string }) => c.status !== "fail")).toBe(true);
    expect(revision.html).toContain("@font-face");
    expect(revision.html).toContain("data:font/woff2;base64,");
    const prompt = String(llm.calls[llm.calls.length - 1][1].content);
    expect(prompt).toContain("Build only the screen: Policy list");
    expect(prompt).toContain("Reference HTML of NjButton");
    expect((await (await app.client.get(`/api/chats/${chat.id}`, bearer(user))).json()).stage).toBe("check");
  });

  it("repairs a failing screen; a build and its repairs count as one request", async () => {
    const llm = kitModel({ screens: [BAD_SCREEN, BAD_SCREEN, GOOD_SCREEN()] });
    const chat = await readyToBuild(llm);
    const before = llm.calls.length;
    const { revision } = await (await build(chat.id, "Policy list")).json();
    expect(llm.calls.length - before).toBe(3);
    expect(String(llm.calls[llm.calls.length - 1].at(-1)!.content)).toContain("#FF0000");
    expect(revision.rules_ok).toBe(true);
    const usage = await (await app.client.get("/api/me/usage", bearer(user))).json();
    expect(usage.day_used).toBe(1);
  });

  it("keeps a screen that still fails after 2 repairs, marked as failing", async () => {
    const chat = await readyToBuild(kitModel({ screens: [BAD_SCREEN, BAD_SCREEN, BAD_SCREEN] }));
    const r = await (await build(chat.id, "Policy list")).json();
    expect(r.revision.rules_ok).toBe(false);
    expect(r.revision.report.some((c: { status: string; detail: string }) => c.status === "fail" && c.detail.includes("#FF0000"))).toBe(true);
    expect(r.reply).toMatch(/failed the kit rules/);
  });

  it("labels versions per screen", async () => {
    const chat = await readyToBuild(kitModel());
    expect((await (await build(chat.id, "Policy list")).json()).revision.id).toBe("A");
    expect((await (await build(chat.id, "Policy detail")).json()).revision.id).toBe("A");
    const b = await (await build(chat.id, "Policy list", "Make the button secondary")).json();
    expect(b.revision.id).toBe("B");
    const c = await (await app.client.get(`/api/chats/${chat.id}`, bearer(user))).json();
    expect(c.revisions.map((r: { screen: string; id: string }) => `${r.screen}/${r.id}`)).toEqual(["Policy list/A", "Policy detail/A", "Policy list/B"]);
  });

  it("sends the current screen and the change request when changing a screen", async () => {
    const llm = kitModel();
    const chat = await readyToBuild(llm);
    await build(chat.id, "Policy list");
    await build(chat.id, "Policy list", "Make the button secondary");
    const prompt = String(llm.calls[llm.calls.length - 1][1].content);
    expect(prompt).toContain("Current version of this screen");
    expect(prompt).toContain("Make the button secondary");
  });

  it("saves nothing and counts nothing when the model fails during a repair", async () => {
    const chat = await readyToBuild(kitModel({ screens: [GOOD_SCREEN(), BAD_SCREEN], failBuildAt: 3 }));
    await build(chat.id, "Policy list");
    const r = await build(chat.id, "Policy list", "change");
    expect(r.status).toBe(502);
    const c = await (await app.client.get(`/api/chats/${chat.id}`, bearer(user))).json();
    expect(c.revisions).toHaveLength(1);
    const usage = await (await app.client.get("/api/me/usage", bearer(user))).json();
    expect(usage.day_used).toBe(1);
  });

  it("saves no version when the answer has no HTML", async () => {
    const chat = await readyToBuild(kitModel({ screens: ["Sorry, I can't.", "Still no.", "No."] }));
    const r = await (await build(chat.id, "Policy list")).json();
    expect(r.revision).toBeNull();
    const c = await (await app.client.get(`/api/chats/${chat.id}`, bearer(user))).json();
    expect(c.revisions).toHaveLength(0);
    expect(c.messages.at(-1).error).toBe(true);
  });

  it("refuses a screen that is not in the approved plan", async () => {
    const chat = await readyToBuild(kitModel());
    expect((await build(chat.id, "Settings")).status).toBe(422);
  });
});

/** Builds both plan screens cleanly and returns their revision ids. */
async function builtBoth(llm = kitModel()) {
  const chat = await readyToBuild(llm);
  const a = await (await build(chat.id, "Policy list")).json();
  const b = await (await build(chat.id, "Policy detail")).json();
  return { chat, list: a.revision.revision_uuid as string, detail: b.revision.revision_uuid as string };
}
const approve = (revId: string, token = user) => app.client.post(`/api/revisions/${revId}/approve`, {}, bearer(token));
const chatOf = async (id: string) => (await app.client.get(`/api/chats/${id}`, bearer(user))).json();

describe("check, approve, move to latest kit, download", () => {
  it("approves a passing screen; the chat is approved once every screen is", async () => {
    const { chat, list, detail } = await builtBoth();
    const r = await approve(list);
    expect(r.status, await r.clone().text()).toBe(200);
    expect((await r.json()).approved).toBe(true);
    expect((await chatOf(chat.id)).stage).toBe("check");
    await approve(detail);
    expect((await chatOf(chat.id)).stage).toBe("approved");
  });

  it("keeps one approved version per screen", async () => {
    const chat = await readyToBuild(kitModel());
    const a = (await (await build(chat.id, "Policy list")).json()).revision.revision_uuid;
    const b = (await (await build(chat.id, "Policy list", "bigger title")).json()).revision.revision_uuid;
    await approve(a);
    await approve(b);
    const revs = (await chatOf(chat.id)).revisions as { revision_uuid: string; approved: boolean }[];
    expect(revs.find((r) => r.revision_uuid === a)!.approved).toBe(false);
    expect(revs.find((r) => r.revision_uuid === b)!.approved).toBe(true);
  });

  it("refuses to approve a screen that failed the rules", async () => {
    const chat = await readyToBuild(kitModel({ screens: [BAD_SCREEN, BAD_SCREEN, BAD_SCREEN] }));
    const rev = (await (await build(chat.id, "Policy list")).json()).revision.revision_uuid;
    const r = await approve(rev);
    expect(r.status).toBe(422);
    expect((await r.json()).detail).toContain("failed the rules");
  });

  it("lets only the owner approve a screen", async () => {
    const { chat, list } = await builtBoth();
    await third(app);
    const other = await app.token(THIRD, THIRD_PW);
    await app.client.post(`/api/chats/${chat.id}/shares`, { email: THIRD, permission: "comment" }, bearer(user));
    expect((await approve(list, other)).status).toBe(404);
  });

  it("re-checks a screen for anyone who can see the chat", async () => {
    const { chat, list } = await builtBoth();
    await third(app);
    const other = await app.token(THIRD, THIRD_PW);
    await app.client.post(`/api/chats/${chat.id}/shares`, { email: THIRD, permission: "view" }, bearer(user));
    const r = await app.client.post(`/api/revisions/${list}/check`, {}, bearer(other));
    expect(r.status, await r.clone().text()).toBe(200);
    expect((await r.json()).rules_ok).toBe(true);
  });

  it("stays on its kit version until moved to the latest, which re-checks the screens", async () => {
    const { chat } = await builtBoth();
    const tokens = { ...(await import("./kits-helpers")).TOKENS };
    tokens.colors = tokens.colors.filter((c) => c.name !== "text");
    const v2 = await app.client.post(`/api/kits/${kitId}/versions`, { files: { "tokens.json": JSON.stringify(tokens) }, remove: [] }, bearer(user));
    expect(v2.status, await v2.clone().text()).toBe(200);
    expect(await chatOf(chat.id)).toMatchObject({ kit_version: 1, kit_latest: 2 });
    expect((await build(chat.id, "Policy list", "again")).status).toBe(200);
    const m = await app.client.post(`/api/chats/${chat.id}/kit/latest`, {}, bearer(user));
    expect(m.status, await m.clone().text()).toBe(200);
    const out = await m.json();
    expect(out.kit_version).toBe(2);
    expect(out.screens.map((x: { rules_ok: boolean }) => x.rules_ok)).toEqual([false, false]);
    expect(JSON.stringify(out.screens[0].report)).toContain("#1A1A1A");
  });

  it("keeps building on a deleted kit, which leaves the kit list", async () => {
    const { chat } = await builtBoth();
    expect((await app.client.delete(`/api/kits/${kitId}`, bearer(user))).status).toBe(204);
    expect((await build(chat.id, "Policy list", "again")).status).toBe(200);
    const list = await (await app.client.get("/api/kits", bearer(user))).json();
    expect(JSON.stringify(list)).not.toContain(kitId);
    expect((await chatOf(chat.id)).kit_removed).toBe(true);
  });

  it("downloads only the approved screens, named by screen", async () => {
    const { chat, list } = await builtBoth();
    await approve(list);
    const r = await app.client.get(`/api/chats/${chat.id}/download`, bearer(user));
    expect(r.status).toBe(200);
    const JSZip = (await import("jszip")).default;
    const zip = await JSZip.loadAsync(Buffer.from(await r.arrayBuffer()));
    expect(Object.keys(zip.files)).toEqual(["Policy list.html"]);
  });
});

describe("final review fixes", () => {
  it("does not send inlined font files back to the model with a change request (#1)", async () => {
    kitId = (await importKit(app, user, sharedKitFiles({ "fonts/Inter-400.woff2": Buffer.alloc(60_000, 7), "widgets/NjChart/meta.json": JSON.stringify({ name: "NjChart", kind: "Chart" }) }))).id;
    const llm = kitModel();
    const chat = await readyToBuild(llm);
    const first = await (await build(chat.id, "Policy list")).json();
    expect(first.revision.html).toContain("data-nj-fonts");
    const r = await build(chat.id, "Policy list", "bigger title");
    expect(r.status, await r.clone().text()).toBe(200);
    const sent = llm.calls.at(-1)!.map((m) => String(m.content)).join("\n");
    expect(sent).toContain("bigger title");
    expect(sent).not.toContain("data:font");
  });

  it("stops repairing when the next call would not fit the model's context, and keeps the failing version (#2)", async () => {
    const huge = BAD_SCREEN.replace("<h1>x</h1>", `<h1>x</h1><!-- ${"x".repeat(30_000)} -->`);
    const llm = kitModel({ screens: [huge, huge, huge] });
    const chat = await readyToBuild(llm);
    app.ctx.llmContext = (async () => 12_000) as never;
    const before = llm.calls.length;
    const r = await build(chat.id, "Policy list");
    expect(r.status, await r.clone().text()).toBe(200);
    const out = await r.json();
    expect(llm.calls.length - before).toBe(1);
    expect(out.revision.rules_ok).toBe(false);
    expect(out.reply).toContain("context");
  });

  it("gives new chats the newest version of every layer, and offers a move when a parent changes (#4)", async () => {
    const core = await importKit(app, user, sharedKitFiles({ "kit.json": JSON.stringify({ name: "Core", layer: "shared" }) }));
    const appKit = await importKit(app, user, {
      "kit.json": JSON.stringify({ name: "EVA", layer: "app", app: "eva", parents: ["Core"] }),
      "tokens.json": JSON.stringify({ colors: [{ name: "accent", hex: "#00796B" }] }),
    });
    const chat = await kitChat(app, user, appKit.id);
    const tokens = { ...(await import("./kits-helpers")).TOKENS, colors: [{ name: "primary", hex: "#0B4EA2", use: "" }, { name: "new", hex: "#123456", use: "" }] };
    expect((await app.client.post(`/api/kits/${core.id}/versions`, { files: { "tokens.json": JSON.stringify(tokens) }, remove: [] }, bearer(user))).status).toBe(200);
    expect((await chatOf(chat.id)).kit_newer).toBe(true);
    const fresh = await kitChat(app, user, appKit.id);
    const { kitOf } = await import("@/server/studio/kit-flow");
    const { chats } = await import("@/server/db/schema");
    const { eq } = await import("drizzle-orm");
    const [row] = await app.ctx.db.select().from(chats).where(eq(chats.id, fresh.id));
    expect((await kitOf(app.ctx, row)).tokens.colors.map((c) => c.hex)).toContain("#123456");
    expect((await chatOf(fresh.id)).kit_newer).toBe(false);
  });

  it("re-checks on approval and un-approves screens that fail a newer kit (#5)", async () => {
    const chat = await readyToBuild(kitModel());
    const a = (await (await build(chat.id, "Policy list")).json()).revision.revision_uuid;
    const b = (await (await build(chat.id, "Policy list", "again")).json()).revision.revision_uuid;
    await approve(b);
    const tokens = { ...(await import("./kits-helpers")).TOKENS };
    tokens.colors = tokens.colors.filter((c) => c.name !== "text");
    await app.client.post(`/api/kits/${kitId}/versions`, { files: { "tokens.json": JSON.stringify(tokens) }, remove: [] }, bearer(user));
    expect((await app.client.post(`/api/chats/${chat.id}/kit/latest`, {}, bearer(user))).status).toBe(200);
    const revs = (await chatOf(chat.id)).revisions as { revision_uuid: string; approved: boolean }[];
    expect(revs.find((r) => r.revision_uuid === b)!.approved).toBe(false);
    expect((await chatOf(chat.id)).stage).toBe("check");
    expect((await approve(a)).status).toBe(422);
  });

  it("serves kit-chat screens with a policy that blocks every network call (#7)", async () => {
    const chat = await readyToBuild(kitModel());
    const rev = (await (await build(chat.id, "Policy list")).json()).revision;
    const r = await app.client.get(rev.view_url, bearer(user));
    expect(r.status).toBe(200);
    expect(r.headers.get("content-security-policy")).toContain("default-src 'none'");
    expect(r.headers.get("content-security-policy")).toContain("sandbox");
  });

  it("adds a kit reset so browser default fonts and link colours don't show (#8)", async () => {
    const chat = await readyToBuild(kitModel());
    const html = (await (await build(chat.id, "Policy list")).json()).revision.html as string;
    expect(html).toContain("data-nj-reset");
    expect(html).toMatch(/h1,h2,h3,h4,h5,h6[^{]*\{font:inherit\}/);
    expect(html).toContain('font-family:"Inter"');
  });
});
