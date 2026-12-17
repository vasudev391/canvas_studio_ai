/** How the studio copes with real model behaviour: cut-off answers, broken pages, bad JSON,
 * requests too big for the context window, text-only models, and streaming to the browser. */
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { ADMIN_EMAIL, ADMIN_PW, bearer, testApp, USER_EMAIL, USER_PW, type TestApp } from "./helpers";
import { chat, fakeLlm, provider } from "./studio-helpers";

const PLAN = JSON.stringify({ summary: "A login form.", from_images: "", screens: [], approach: "One card.", questions: [] });
const PAGE = "<!DOCTYPE html><html><body><h1>Login</h1></body></html>";

let app: TestApp;
let admin: string;
let user: string;
let cid: string;
beforeEach(async () => {
  app = await testApp();
  admin = await app.token(ADMIN_EMAIL, ADMIN_PW, true);
  user = await app.token(USER_EMAIL, USER_PW);
  await provider(app, admin);
  cid = (await chat(app, user)).id;
});
afterEach(() => app.close());

const build = (body: Record<string, unknown> = {}) => app.client.post("/api/generate-ui", { chat_id: cid, prompt: "Login screen", ...body }, bearer(user));
const messages = async () => (await (await app.client.get(`/api/chats/${cid}`, bearer(user))).json()).messages as { sender: string; text: string }[];

describe("building a screen", () => {
  it("continues an answer cut off by the output limit", async () => {
    const fake = fakeLlm([{ text: "Built it.\n```html\n<!DOCTYPE html><html><body><h1>Lo", finish_reason: "length" }, "```html\ngin</h1></body></html>\n```"]);
    app.ctx.llm = fake;
    const r = await build();
    expect(r.status, await r.clone().text()).toBe(200);
    const out = await r.json();
    expect(out.revision.html).toBe(PAGE);
    expect(out.steps).toContain("The answer hit the output limit, so the model continued it.");
    expect(fake.calls).toHaveLength(2);
    expect(fake.calls[1].at(-2)).toMatchObject({ role: "assistant" });
    expect(String(fake.calls[1].at(-1)!.content)).toContain("Continue exactly where you stopped");
  });

  it("sends a page that loads files from outside back once for repair", async () => {
    const cdn = '```html\n<!DOCTYPE html><html><head><script src="https://cdn.example.com/x.js"></script></head><body></body></html>\n```';
    const fake = fakeLlm([cdn, `Fixed.\n\`\`\`html\n${PAGE}\n\`\`\``]);
    app.ctx.llm = fake;
    const out = await (await build()).json();
    expect(out.revision.html).toBe(PAGE);
    expect(String(fake.calls[1].at(-1)!.content)).toContain("cdn.example.com");
    expect(out.reply).toContain("Fixed:");
  });

  it("keeps the page with a note when the repair doesn't help", async () => {
    const cdn = '```html\n<!DOCTYPE html><html><body><img src="https://img.example.com/a.png"></body></html>\n```';
    app.ctx.llm = fakeLlm([cdn, "Sorry, I can't."]);
    const out = await (await build()).json();
    expect(out.revision.html).toContain("img.example.com");
    expect(out.reply).toContain("Note: It loads files from outside the page");
  });

  it("builds without thinking and with the build task", async () => {
    const fake = fakeLlm(`\`\`\`html\n${PAGE}\n\`\`\``);
    app.ctx.llm = fake;
    await build();
    expect(fake.options[0]).toMatchObject({ task: "build", maxTokens: 8192 });
  });
});

describe("planning", () => {
  it("asks for the plan's JSON shape and repairs a broken answer once", async () => {
    const fake = fakeLlm(["Here is the plan: {summary: oops", PLAN]);
    app.ctx.llm = fake;
    const r = await app.client.post("/api/plan-ui", { chat_id: cid, prompt: "Login" }, bearer(user));
    expect(r.status, await r.clone().text()).toBe(200);
    expect((await r.json()).plan.summary).toBe("A login form.");
    expect(fake.options[0]).toMatchObject({ task: "plan", schema: { name: "design_plan" } });
    expect(String(fake.calls[1].at(-1)!.content)).toContain("wasn't valid JSON");
  });
});

describe("fitting the context window", () => {
  it("shortens documents so the request fits, and says so", async () => {
    app.ctx.llmContext = async () => 12_000;
    const fake = fakeLlm(`\`\`\`html\n${PAGE}\n\`\`\``);
    app.ctx.llm = fake;
    const doc = "Requirement. ".repeat(4000); // 52,000 characters
    const out = await (await build({ files: [{ name: "srs.txt", mime: "text/plain", text: doc }] })).json();
    expect(out.revision).not.toBeNull();
    expect(out.steps.join(" ")).toMatch(/Used the first [\d,]+ characters of each document/);
    const sent = String(fake.calls[0][1].content);
    expect(sent.length).toBeLessThan(doc.length);
    expect((await messages()).some((m) => m.text.startsWith("Used the first"))).toBe(true);
  });

  it("refuses a request that can't fit, before saving anything", async () => {
    app.ctx.llmContext = async () => 4_000;
    app.ctx.llm = fakeLlm();
    const r = await build({ prompt: "x".repeat(15_000) });
    expect(r.status).toBe(422);
    expect((await r.json()).detail).toMatch(/too long for the AI model/);
    expect(await messages()).toHaveLength(0);
  });
});

describe("screenshots on a text-only model", () => {
  it("leaves the image out and tells the person why", async () => {
    const fake = fakeLlm(`\`\`\`html\n${PAGE}\n\`\`\``);
    app.ctx.llm = fake;
    const out = await (await build({ files: [{ name: "s.png", mime: "image/png", data_url: "data:image/png;base64,iVBORw0KGgo=" }] })).json();
    expect(typeof fake.calls[0][1].content).toBe("string");
    expect(out.steps[0]).toMatch(/^Skipped 1 screenshot: this AI model can't read images/);
  });
});

describe("streaming", () => {
  it("sends progress, the text as it is written, then the result", async () => {
    app.ctx.llm = fakeLlm(`Built it.\n\`\`\`html\n${PAGE}\n\`\`\``);
    const r = await app.client.post("/api/generate-ui", { chat_id: cid, prompt: "Login" }, { ...bearer(user), Accept: "text/event-stream" });
    expect(r.headers.get("content-type")).toContain("text/event-stream");
    const events = (await r.text())
      .split("\n\n")
      .filter((b) => b.startsWith("event:"))
      .map((b) => ({ event: b.split("\n")[0].slice(7), data: JSON.parse(b.split("\n")[1].slice(6)) }));
    expect(events.map((e) => e.event)).toEqual(["status", "text", "done"]);
    expect(events[0].data).toEqual({ stage: "writing" });
    expect(events[1].data.append).toContain("<h1>Login</h1>");
    expect(events[2].data.revision.html).toBe(PAGE);
  });

  it("reports errors as an event", async () => {
    app.ctx.llm = fakeLlm(undefined, true);
    const r = await app.client.post("/api/generate-ui", { chat_id: cid, prompt: "Login" }, { ...bearer(user), Accept: "text/event-stream" });
    const text = await r.text();
    expect(text).toContain("event: error");
    expect(text).toContain('"status":502');
  });
});
