/** Stage 0: the model drafts kits from a Flutter monorepo; a person reviews and publishes. */
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { eq } from "drizzle-orm";
import { kits, usageEvents } from "@/server/db/schema";
import { draftDone, groupPatterns } from "@/server/kits/draft";
import type { ChatMessage } from "@/server/llm/client";
import { ADMIN_EMAIL, ADMIN_PW, bearer, testApp, USER_EMAIL, USER_PW, type TestApp } from "./helpers";
import { MONOREPO } from "./kits-helpers";
import { provider, THIRD, THIRD_PW, third } from "./studio-helpers";

const sys = (msgs: ChatMessage[]) => String(msgs[0].content);
const lastUser = (msgs: ChatMessage[]) => String(msgs[msgs.length - 1].content);

/** Answers each stage-0 prompt by what it asks for. `widgetAnswers` are used in turn for K2 calls. */
function draftModel(opts: { widgetAnswers?: string[]; failOn?: "K4" } = {}) {
  const calls: ChatMessage[][] = [];
  const widgetQueue = [...(opts.widgetAnswers ?? [])];
  const fn = async (_p: unknown, msgs: ChatMessage[]): Promise<[string, { prompt_tokens: number; completion_tokens: number }]> => {
    calls.push(msgs);
    const s = sys(msgs);
    const usage = { prompt_tokens: 5, completion_tokens: 5 };
    if (s.includes("design constants")) {
      const draft = JSON.parse(/```json\n([\s\S]*?)\n```/.exec(lastUser(msgs))![1]);
      return [JSON.stringify({ ...draft, colors: draft.colors.map((c: { name: string; hex: string }) => ({ ...c, use: `use of ${c.name}` })), notes: [] }), usage];
    }
    if (s.includes("one Flutter common widget")) {
      const name = /Widget name: (\w+)/.exec(lastUser(msgs))?.[1] ?? /data-nj-widget="(\w+)"/.exec(lastUser(msgs))?.[1] ?? "W";
      const next = widgetQueue.length ? widgetQueue.shift()! : null;
      const html = next ?? `<div data-nj-widget="${name}" style="color:#0B4EA2;font-size:14px">${name}</div>`;
      return [`\`\`\`json\n${JSON.stringify({ name, kind: "Widget", when_to_use: `Use ${name}`, options: {}, required: [] })}\n\`\`\`\n\`\`\`html\n${html}\n\`\`\``, usage];
    }
    if (s.includes("one screen of a Flutter app")) {
      if (opts.failOn === "K4") throw new Error("model server is down");
      return [JSON.stringify({ screen: "S", purpose: "List policies", structure: ["AppBar: NjAppBar"], dialogs: [], states: [], off_kit: [] }), usage];
    }
    if (s.includes("design rules")) {
      return [JSON.stringify({ rules: [{ id: "R1", text: "Lists use NjPolicyCard.", from: "PolicyListScreen" }], patterns: [{ name: "list-page", description: "Search + cards", widgets: ["NjSearchBar", "NjPolicyCard"] }] }), usage];
    }
    return ["{}", usage];
  };
  return Object.assign(fn, { calls });
}

let app: TestApp;
let admin: string;
let user: string;
beforeEach(async () => {
  app = await testApp();
  admin = await app.token(ADMIN_EMAIL, ADMIN_PW, true);
  user = await app.token(USER_EMAIL, USER_PW);
  await provider(app, admin);
});
afterEach(() => app.close());

async function startDraft(token = user) {
  const r = await app.client.post("/api/kits/draft", { files: MONOREPO, binaries: [{ name: "fonts/Inter-400.woff2", data_url: "data:font/woff2;base64,AAAA" }] }, bearer(token));
  expect(r.status, await r.clone().text()).toBe(200);
  const { draft_id } = await r.json();
  await draftDone(draft_id);
  return draft_id as string;
}

describe("drafting kits from code", () => {
  it("drafts one kit per package with widget HTML, rules and patterns", async () => {
    app.ctx.llm = draftModel() as never;
    const id = await startDraft();
    const d = await (await app.client.get(`/api/kits/draft/${id}`, bearer(user))).json();
    expect(d.status).toBe("ready");
    expect(d.packages.map((p: { name: string; role: string }) => `${p.name}:${p.role}`).sort()).toEqual(["app_a:app", "app_b:app", "core_ui:shared", "insurance:module"]);
    const core = d.packages.find((p: { name: string }) => p.name === "core_ui");
    expect(core.files).toContain("widgets/NjCard/widget.html");
    expect(core.files).toContain("tokens.json");
    expect(core.files).toContain("fonts/Inter-400.woff2");
    const insurance = d.packages.find((p: { name: string }) => p.name === "insurance");
    expect(insurance.files).toContain("rules.md");
    expect(insurance.files).toContain("patterns/list-page/pattern.html");
    expect(insurance.screens).toEqual([expect.objectContaining({ name: "PolicyListScreen", widgets: ["NjAppBar", "NjSearchBar", "NjPolicyCard", "NjPrimaryButton"] })]);
    const tokens = JSON.parse(await (await app.client.get(`/api/kits/draft/${id}/files?package=core_ui&path=tokens.json`, bearer(user))).text());
    expect(tokens.colors[0]).toMatchObject({ hex: "#0B4EA2", use: "use of primary" });
    const events = await app.ctx.db.select().from(usageEvents).where(eq(usageEvents.kind, "kit-draft"));
    expect(events.length).toBeGreaterThan(5);
  });

  it("repairs widget HTML that uses an off-kit colour, at most twice", async () => {
    const bad = `<div data-nj-widget="NjCard" style="color:#FF0000">x</div>`; // NjCard is the first widget drafted
    const llm = draftModel({ widgetAnswers: [bad, bad, bad] });
    app.ctx.llm = llm as never;
    const id = await startDraft();
    const repairs = llm.calls.filter((m) => m.length > 2 && lastUser(m).includes("#FF0000"));
    expect(repairs.length).toBe(2);
    const d = await (await app.client.get(`/api/kits/draft/${id}`, bearer(user))).json();
    const core = d.packages.find((p: { name: string }) => p.name === "core_ui");
    const failed = core.widgets.find((w: { name: string }) => w.name === "NjCard");
    expect(failed.rules_ok).toBe(false);
    expect(core.files).toContain("widgets/NjCard/report.json");
  });

  it("keeps finished work when the model fails part way", async () => {
    app.ctx.llm = draftModel({ failOn: "K4" }) as never;
    const id = await startDraft();
    const d = await (await app.client.get(`/api/kits/draft/${id}`, bearer(user))).json();
    expect(d.status).toBe("failed");
    expect(d.error).toContain("model server is down");
    expect(d.packages.find((p: { name: string }) => p.name === "core_ui").files).toContain("widgets/NjCard/widget.html");
  });

  it("publishes reviewed kits with their layers linked", async () => {
    app.ctx.llm = draftModel() as never;
    const id = await startDraft();
    const r = await app.client.post(`/api/kits/draft/${id}/publish`, { packages: [], visibility: "private" }, bearer(user));
    expect(r.status, await r.clone().text()).toBe(200);
    const made = (await r.json()).kits as { id: string; name: string; layer: string; parent_ids: string[] }[];
    const by = Object.fromEntries(made.map((k) => [k.name, k]));
    expect(by.app_a.parent_ids.sort()).toEqual([by.core_ui.id, by.insurance.id].sort());
    expect(by.insurance.layer).toBe("module");
    expect((await app.ctx.db.select().from(kits)).length).toBe(4);
  });

  it("lets a person change a package's layer and edit files before publishing", async () => {
    app.ctx.llm = draftModel() as never;
    const id = await startDraft();
    const r = await app.client.post(
      `/api/kits/draft/${id}/publish`,
      { packages: [{ name: "app_b", include: false }, { name: "core_ui", files: { "rules.md": "R1 Edited by a person." } }], visibility: "private" },
      bearer(user),
    );
    const made = (await r.json()).kits as { name: string; id: string }[];
    expect(made.map((k) => k.name).sort()).toEqual(["app_a", "core_ui", "insurance"]);
    const core = await (await app.client.get(`/api/kits/${made.find((k) => k.name === "core_ui")!.id}`, bearer(user))).json();
    expect(core.manifest.rules).toEqual([{ id: "R1", text: "Edited by a person.", from: "" }]);
  });

  it("hides a draft from other people", async () => {
    app.ctx.llm = draftModel() as never;
    const id = await startDraft();
    await third(app);
    const other = await app.token(THIRD, THIRD_PW);
    expect((await app.client.get(`/api/kits/draft/${id}`, bearer(other))).status).toBe(404);
  });
});

describe("groupPatterns", () => {
  it("groups screens with the same widget sequence, ignoring repeats", () => {
    const g = groupPatterns([
      { name: "A", widgets: ["AppBar", "SearchBar", "Card", "Card"] },
      { name: "B", widgets: ["AppBar", "SearchBar", "Card"] },
      { name: "C", widgets: ["AppBar", "Form"] },
    ]);
    expect(g[0]).toMatchObject({ widgets: ["AppBar", "SearchBar", "Card"], screens: ["A", "B"], count: 2 });
    expect(g).toHaveLength(2);
  });
});

describe("one draft at a time (final review #10)", () => {
  it("refuses a second draft while one is running, and marks a draft left running by a restart as failed", async () => {
    let release!: () => void;
    const gate = new Promise<void>((r) => (release = r));
    const slow = draftModel();
    app.ctx.llm = (async (...a: Parameters<typeof slow>) => (await gate, slow(...a))) as never;
    const first = await app.client.post("/api/kits/draft", { files: MONOREPO }, bearer(user));
    expect(first.status).toBe(200);
    const second = await app.client.post("/api/kits/draft", { files: MONOREPO }, bearer(user));
    expect(second.status).toBe(409);
    release();
    await draftDone((await first.json()).draft_id);

    // A state file that says running, with no job behind it (the server restarted).
    const { draft_id } = await (await app.client.post("/api/kits/draft", { files: MONOREPO }, bearer(user))).json();
    await draftDone(draft_id);
    const { readFileSync, writeFileSync } = await import("node:fs");
    const path = (await import("node:path")).default;
    const f = path.join(app.ctx.settings.STORAGE_DIR, "kit-drafts", draft_id, "state.json");
    writeFileSync(f, JSON.stringify({ ...JSON.parse(readFileSync(f, "utf8")), status: "running" }));
    const d = await (await app.client.get(`/api/kits/draft/${draft_id}`, bearer(user))).json();
    expect(d.status).toBe("failed");
    expect(d.error).toContain("stopped");
  });
});
