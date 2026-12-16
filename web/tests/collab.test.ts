import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { auditLogs } from "@/server/db/schema";
import { ADMIN_EMAIL, ADMIN_PW, bearer, testApp, USER_EMAIL, USER_PW, type TestApp } from "./helpers";
import { fakeLlm, provider, third, THIRD, THIRD_PW } from "./studio-helpers";

const PROFILE = {
  colors: [{ name: "primary", hex: "#0A5CFF" }],
  font_family: "Figtree",
  widgets: [{ name: "NjCard", kind: "card", uses: 9, reuse: true }],
};

let app: TestApp;
let admin: string;
let user: string;
beforeEach(async () => {
  app = await testApp();
  admin = await app.token(ADMIN_EMAIL, ADMIN_PW, true);
  user = await app.token(USER_EMAIL, USER_PW);
});
afterEach(() => app.close());

const get = (path: string, token: string) => app.client.get(path, bearer(token)).then((r) => r.json());

async function project(token: string): Promise<string> {
  const r = await app.client.post("/api/projects", { name: "Partner app", profile: PROFILE, state_management: "Riverpod" }, bearer(token));
  return (await r.json()).id;
}

async function style(token: string, visibility = "everyone") {
  const pid = await project(token);
  const r = await app.client.post("/api/styles", { name: "Partner blue", description: "Cards and blue", source_project_id: pid, visibility }, bearer(token));
  expect(r.status, await r.clone().text()).toBe(200);
  return r.json();
}

async function chatWithRevision(ownerToken: string): Promise<string> {
  app.ctx.llm = fakeLlm();
  const pid = await provider(app, admin);
  const c = await (await app.client.post("/api/chats", { title: "Loan form" }, bearer(ownerToken))).json();
  await app.client.post("/api/generate-ui", { chat_id: c.id, prompt: "loan form", provider_id: pid, files: [] }, bearer(ownerToken));
  return c.id;
}

const actions = async () => new Set((await app.ctx.db.select().from(auditLogs)).map((a) => a.action));

describe("styles", () => {
  it("copies the profile when published from a project", async () => {
    const s = await style(user);
    expect(s.profile.colors[0].hex).toBe("#0A5CFF");
    expect(s).toMatchObject({ version: 1, is_official: false, use_count: 0, owner_name: "Cat Deo" });
  });

  it("refuses to publish someone else's project", async () => {
    const pid = await project(admin);
    const r = await app.client.post("/api/styles", { name: "x", source_project_id: pid, visibility: "everyone" }, bearer(user));
    expect(r.status).toBe(404);
  });

  it("hides private styles from others and shows everyone styles", async () => {
    await style(user, "private");
    expect((await get("/api/styles", admin)).styles).toEqual([]);
    await style(user, "everyone");
    expect((await get("/api/styles", admin)).styles).toHaveLength(1);
  });

  it("lets only the owner edit, and a profile change bumps the version", async () => {
    const s = await style(user);
    expect((await app.client.patch(`/api/styles/${s.id}`, { name: "Hack" }, bearer(admin))).status).toBe(404);
    let r = await (await app.client.patch(`/api/styles/${s.id}`, { name: "Partner blue 2" }, bearer(user))).json();
    expect(r.version).toBe(1);
    r = await (await app.client.patch(`/api/styles/${s.id}`, { profile: { ...PROFILE, font_family: "Inter" } }, bearer(user))).json();
    expect(r.version).toBe(2);
    expect(r.profile.font_family).toBe("Inter");
  });

  it("makes official admin-only, listed first, and audited", async () => {
    const first = await style(user);
    const second = await style(user);
    expect((await app.client.put(`/api/admin/styles/${second.id}/official`, { official: true }, bearer(user))).status).toBe(403);
    const r = await app.client.put(`/api/admin/styles/${second.id}/official`, { official: true }, bearer(admin));
    expect(r.status).toBe(200);
    expect((await r.json()).is_official).toBe(true);
    expect((await get("/api/styles", user)).styles.map((s: { id: string }) => s.id)).toEqual([second.id, first.id]);
    expect(await actions()).toContain("style.official");
  });

  it("feeds a chat's style into the prompt and counts its use", async () => {
    const fake = fakeLlm();
    app.ctx.llm = fake;
    const pid = await provider(app, admin);
    const s = await style(user);
    const c = await (await app.client.post("/api/chats", { title: "Login", style_id: s.id }, bearer(admin))).json();
    expect(c.style_id).toBe(s.id);
    await app.client.post("/api/generate-ui", { chat_id: c.id, prompt: "login", provider_id: pid, files: [] }, bearer(admin));
    const system = String(fake.calls[0][0].content);
    expect(system).toContain("#0A5CFF");
    expect(system).toContain("NjCard");
    expect(system).toContain("Partner blue");
    expect((await get("/api/styles", user)).styles[0].use_count).toBe(1);
  });

  it("won't start a chat with someone else's private style", async () => {
    const s = await style(user, "private");
    expect((await app.client.post("/api/chats", { title: "x", style_id: s.id }, bearer(admin))).status).toBe(404);
  });

  it("drops a deleted style and the chat falls back", async () => {
    const s = await style(user);
    const c = await (await app.client.post("/api/chats", { title: "x", style_id: s.id }, bearer(admin))).json();
    expect((await app.client.delete(`/api/styles/${s.id}`, bearer(user))).status).toBe(204);
    expect((await get("/api/styles", admin)).styles).toEqual([]);
    expect((await get(`/api/chats/${c.id}`, admin)).style_removed).toBe(true);
  });
});

describe("shares", () => {
  it("lets a viewer read but not comment or generate", async () => {
    await third(app);
    const neha = await app.token(THIRD, THIRD_PW);
    const cid = await chatWithRevision(user);
    const r = await app.client.post(`/api/chats/${cid}/shares`, { email: " NEHA@njgroup.in ", permission: "view" }, bearer(user));
    expect(r.status, await r.clone().text()).toBe(200);
    const shared = (await get("/api/shared-with-me", neha)).chats;
    expect(shared[0]).toMatchObject({ id: cid, permission: "view", owner_name: "Cat Deo" });
    expect((await get(`/api/shared/${cid}`, neha)).revisions[0].id).toBe("A");
    expect((await app.client.post(`/api/chats/${cid}/comments`, { body: "Bigger button", revision: "A" }, bearer(neha))).status).toBe(403);
    expect((await app.client.post("/api/generate-ui", { chat_id: cid, prompt: "x", files: [] }, bearer(neha))).status).toBe(404);
  });

  it("follows the share rules", async () => {
    await third(app, "pending");
    const cid = await chatWithRevision(user);
    const share = (email: string, token: string) => app.client.post(`/api/chats/${cid}/shares`, { email, permission: "view" }, bearer(token));
    const me = await share(USER_EMAIL, user);
    expect(me.status).toBe(422);
    expect((await me.json()).detail).toBe("You already own this chat.");
    const nobody = await share("ghost@njgroup.in", user);
    expect(nobody.status).toBe(404);
    expect((await nobody.json()).detail).toBe("No active account uses that email.");
    expect((await share(THIRD, user)).status).toBe(404);
    expect((await share(ADMIN_EMAIL, admin)).status).toBe(404);
  });

  it("updates the permission on a re-share, and unsharing removes access", async () => {
    await third(app);
    const neha = await app.token(THIRD, THIRD_PW);
    const cid = await chatWithRevision(user);
    await app.client.post(`/api/chats/${cid}/shares`, { email: THIRD, permission: "view" }, bearer(user));
    await app.client.post(`/api/chats/${cid}/shares`, { email: THIRD, permission: "comment" }, bearer(user));
    const shares = (await get(`/api/chats/${cid}/shares`, user)).shares;
    expect(shares).toHaveLength(1);
    expect(shares[0].permission).toBe("comment");
    expect((await app.client.delete(`/api/shares/${shares[0].id}`, bearer(user))).status).toBe(204);
    expect((await app.client.get(`/api/shared/${cid}`, bearer(neha))).status).toBe(404);
    const done = await actions();
    expect(done).toContain("chat.share");
    expect(done).toContain("chat.unshare");
  });

  it("forks a revision into my own chat, with its own file", async () => {
    await third(app);
    const neha = await app.token(THIRD, THIRD_PW);
    const cid = await chatWithRevision(user);
    expect((await app.client.post(`/api/chats/${cid}/fork`, {}, bearer(neha))).status).toBe(404); // not shared yet
    await app.client.post(`/api/chats/${cid}/shares`, { email: THIRD, permission: "view" }, bearer(user));
    const r = await app.client.post(`/api/chats/${cid}/fork`, { revision: "A" }, bearer(neha));
    expect(r.status, await r.clone().text()).toBe(200);
    const fork = await r.json();
    expect(fork.id).not.toBe(cid);
    expect(fork.title).toBe("Loan form (copy)");
    expect(fork.revisions.map((x: { id: string }) => x.id)).toEqual(["A"]);
    expect(fork.revisions[0].html).toContain("<h1>Login</h1>");
    expect(fork.revisions[0].revision_id).not.toBe((await get(`/api/chats/${cid}`, user)).revisions[0].revision_id);
    expect((await get("/api/chats", neha)).chats.map((c: { id: string }) => c.id)).toEqual([fork.id]);
    expect(await (await app.client.get(fork.revisions[0].view_url, bearer(neha))).text()).toContain("<h1>Login</h1>");
    // Forking with no body works too.
    expect((await app.client.request("POST", `/api/chats/${cid}/fork`, { headers: bearer(neha) })).status).toBe(200);
  });
});

describe("comments", () => {
  it("follows comment permissions, and resolves and reopens", async () => {
    await third(app);
    const neha = await app.token(THIRD, THIRD_PW);
    const cid = await chatWithRevision(user);
    await app.client.post(`/api/chats/${cid}/shares`, { email: THIRD, permission: "comment" }, bearer(user));
    const r = await app.client.post(`/api/chats/${cid}/comments`, { body: "Make the CTA full width", revision: "A", x: 0.5, y: 0.9 }, bearer(neha));
    expect(r.status, await r.clone().text()).toBe(200);
    const c = await r.json();
    expect(c).toMatchObject({ author_name: "Neha Joshi", resolved: false });
    const reply = await (await app.client.post(`/api/chats/${cid}/comments`, { body: "Agreed", parent_id: c.id }, bearer(user))).json();
    expect(reply.parent_id).toBe(c.id);
    expect((await app.client.post(`/api/chats/${cid}/comments`, { body: "  " }, bearer(user))).status).toBe(422);
    expect((await app.client.get(`/api/chats/${cid}/comments`, bearer(admin))).status).toBe(404);
    expect((await (await app.client.post(`/api/comments/${c.id}/resolve`, undefined, bearer(user))).json()).resolved).toBe(true);
    expect((await (await app.client.post(`/api/comments/${c.id}/reopen`, undefined, bearer(neha))).json()).resolved).toBe(false);
    expect((await app.client.delete(`/api/comments/${c.id}`, bearer(user))).status).toBe(403);
    expect((await app.client.delete(`/api/comments/${c.id}`, bearer(neha))).status).toBe(204);
    expect((await get(`/api/chats/${cid}/comments`, user)).comments.map((x: { body: string }) => x.body)).toEqual(["Agreed"]);
  });
});
