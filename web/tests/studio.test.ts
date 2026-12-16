import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { llmProviders, usageEvents, userLimits } from "@/server/db/schema";
import { ADMIN_EMAIL, ADMIN_PW, bearer, testApp, USER_EMAIL, USER_PW, type TestApp } from "./helpers";
import { chat, fakeLlm, provider, userId } from "./studio-helpers";

let app: TestApp;
let admin: string;
let user: string;
beforeEach(async () => {
  app = await testApp();
  admin = await app.token(ADMIN_EMAIL, ADMIN_PW, true);
  user = await app.token(USER_EMAIL, USER_PW);
});
afterEach(() => app.close());

const gen = (chatId: string, pid: string, extra: Record<string, unknown> = {}) =>
  app.client.post("/api/generate-ui", { chat_id: chatId, prompt: "x", provider_id: pid, files: [], ...extra }, bearer(user));

describe("studio", () => {
  it("shows a user only their own chats", async () => {
    await chat(app, admin, "Admin chat");
    const mine = await chat(app, user, "My chat");
    const list = (await (await app.client.get("/api/chats", bearer(user))).json()).chats;
    expect(list.map((c: { title: string }) => c.title)).toEqual(["My chat"]);
    const other = (await (await app.client.get("/api/chats", bearer(admin))).json()).chats[0];
    expect((await app.client.get(`/api/chats/${other.id}`, bearer(user))).status).toBe(404);
    expect((await app.client.get(`/api/chats/${mine.id}`, bearer(user))).status).toBe(200);
  });

  it("saves a revision and a usage event when generating", async () => {
    const fake = fakeLlm();
    app.ctx.llm = fake;
    const pid = await provider(app, admin);
    const c = await chat(app, user);
    const r = await gen(c.id, pid, { prompt: "A login screen", files: [{ name: "brd.txt", mime: "text/plain", text: "Fields: email" }] });
    expect(r.status).toBe(200);
    const body = await r.json();
    expect(body.revision.id).toBe("A");
    expect(body.revision.html).toContain("<h1>Login</h1>");
    expect(body.reply).toBe("Built a login screen.");
    expect(JSON.stringify(fake.calls[0])).toContain("Fields: email");
    const full = await (await app.client.get(`/api/chats/${c.id}`, bearer(user))).json();
    expect(full.messages.map((m: { sender: string }) => m.sender)).toEqual(["user", "ai"]);
    expect(full.messages[0].attachments[0].name).toBe("brd.txt");
    expect(full.revisions).toHaveLength(1);
    const events = await app.ctx.db.select().from(usageEvents);
    expect(events).toHaveLength(1);
    expect(events[0]).toMatchObject({ success: true, kind: "generate" });
  });

  it("makes the second generation revision B and sends the previous HTML", async () => {
    const fake = fakeLlm();
    app.ctx.llm = fake;
    const pid = await provider(app, admin);
    const c = await chat(app, user);
    await gen(c.id, pid);
    const r = await gen(c.id, pid);
    expect((await r.json()).revision.id).toBe("B");
    expect(JSON.stringify(fake.calls[1])).toContain("<h1>Login</h1>");
  });

  it("refuses over the limit without calling the model", async () => {
    const fake = fakeLlm();
    app.ctx.llm = fake;
    const pid = await provider(app, admin);
    const c = await chat(app, user);
    const uid = await userId(app, USER_EMAIL);
    const at = new Date(Date.now() - 60_000);
    await app.ctx.db.insert(usageEvents).values(Array.from({ length: 20 }, () => ({ user_id: uid, kind: "generate", success: true, created_at: at })));
    const r = await gen(c.id, pid);
    expect(r.status).toBe(429);
    expect((await r.json()).detail).toContain("generations today");
    expect(fake.calls).toEqual([]);
  });

  it("records a model failure without counting it", async () => {
    app.ctx.llm = fakeLlm(undefined, true);
    const pid = await provider(app, admin);
    const c = await chat(app, user);
    const r = await gen(c.id, pid);
    expect(r.status).toBe(502);
    expect((await r.json()).detail).toContain("model server is down");
    const [e, ...rest] = await app.ctx.db.select().from(usageEvents);
    expect(rest).toEqual([]);
    expect(e.success).toBe(false);
    expect((await (await app.client.get("/api/me/usage", bearer(user))).json()).day_used).toBe(0);
  });

  it("never returns the provider key and stores it encrypted", async () => {
    await provider(app, admin);
    const body = await (await app.client.get("/api/llm/providers", bearer(user))).json();
    const p = body.providers[0];
    expect(p).not.toHaveProperty("api_key");
    expect(p.has_api_key).toBe(true);
    expect(body.active_id).toBe(p.id);
    const [row] = await app.ctx.db.select().from(llmProviders);
    expect(row.api_key_encrypted).toBeTruthy();
    expect(row.api_key_encrypted).not.toContain("sk-secret");
  });

  it("gives a plain user 403 on writing a provider", async () => {
    const r = await app.client.post("/api/llm/providers", { name: "x", kind: "vllm", base_url: "http://x", model: "m" }, bearer(user));
    expect(r.status).toBe(403);
  });

  it("keeps projects per user, with their design profile", async () => {
    const profile = { colors: [{ name: "primary", hex: "#FF6B3D" }], widgets: [{ name: "NjButton", kind: "button", uses: 4, reuse: true }] };
    const r = await app.client.post("/api/projects", { name: "NJ App", profile, state_management: "Riverpod" }, bearer(user));
    expect(r.status).toBe(200);
    const created = await r.json();
    expect(created.widget_count).toBe(1);
    const pid = created.id;
    expect((await (await app.client.get("/api/projects", bearer(admin))).json()).projects).toEqual([]);
    const prof = () => app.client.get(`/api/projects/${pid}/profile`, bearer(user)).then((x) => x.json());
    expect((await prof()).colors[0].hex).toBe("#FF6B3D");
    expect((await app.client.patch(`/api/projects/${pid}/widgets/NjButton`, { reuse: false }, bearer(user))).status).toBe(204);
    expect((await prof()).widgets[0].reuse).toBe(false);
    expect((await app.client.delete(`/api/projects/${pid}`, bearer(user))).status).toBe(204);
    expect((await (await app.client.get("/api/projects", bearer(user))).json()).projects).toEqual([]);
  });

  it("counts analyze-brd as an srs event", async () => {
    app.ctx.llm = fakeLlm('{"summary": "Loans app", "screens": [{"code": "S1", "name": "Apply"}], "questions": ["Max amount?"]}');
    const pid = await provider(app, admin);
    const r = await app.client.post("/api/analyze-brd", { provider_id: pid, file: { name: "brd.txt", mime: "text/plain", text: "..." } }, bearer(user));
    expect(r.status).toBe(200);
    expect((await r.json()).screens[0].name).toBe("Apply");
    const events = await app.ctx.db.select().from(usageEvents);
    expect(events.map((e) => e.kind)).toEqual(["srs"]);
  });

  it("enforces a user's model allowlist", async () => {
    app.ctx.llm = fakeLlm();
    const allowed = await provider(app, admin);
    const other = (
      await (await app.client.post("/api/llm/providers", { name: "Other", kind: "vllm", base_url: "http://other/v1", model: "m2" }, bearer(admin))).json()
    ).id;
    // Set directly: the admin limits route arrives with the admin module.
    await app.ctx.db.insert(userLimits).values({ user_id: await userId(app, USER_EMAIL), allowed_provider_ids: [allowed] });
    const c = await chat(app, user);
    const r = await gen(c.id, other);
    expect(r.status).toBe(403);
    expect((await r.json()).detail).toBe("Your account can't use this AI model. Ask an admin.");
    expect((await gen(c.id, allowed)).status).toBe(200);
  });
});
