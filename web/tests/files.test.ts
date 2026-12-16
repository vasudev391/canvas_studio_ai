/** Generated HTML is stored as files and only reachable through guarded endpoints. */
import { existsSync, readFileSync, statSync } from "node:fs";
import { dirname, join } from "node:path";
import JSZip from "jszip";
import { and, eq, isNull } from "drizzle-orm";
import { afterEach, describe, expect, it } from "vitest";
import { auditLogs, chatShares, revisions } from "@/server/db/schema";
import { ADMIN_EMAIL, ADMIN_PW, bearer, testApp, USER_EMAIL, USER_PW, type TestApp } from "./helpers";
import { chat, fakeLlm, provider, third, THIRD, THIRD_PW } from "./studio-helpers";

let app: TestApp;
afterEach(() => app.close());

async function setup(times = 1, over: Record<string, string> = {}) {
  app = await testApp(over);
  const admin = await app.token(ADMIN_EMAIL, ADMIN_PW, true);
  const user = await app.token(USER_EMAIL, USER_PW);
  app.ctx.llm = fakeLlm();
  const pid = await provider(app, admin);
  const c = await chat(app, user);
  const revs = [];
  for (let i = 0; i < times; i++) {
    const r = await app.client.post("/api/generate-ui", { chat_id: c.id, prompt: "A login screen", provider_id: pid }, bearer(user));
    expect(r.status, await r.clone().text()).toBe(200);
    revs.push((await r.json()).revision);
  }
  return { admin, user, chat: c, rev: revs[0], revs };
}

describe("html files", () => {
  it("writes HTML to a file under the owner, not the database", async () => {
    const { chat: c, rev } = await setup();
    const [row] = await app.ctx.db.select().from(revisions).where(eq(revisions.id, rev.revision_id));
    expect(row.html).toBe("");
    expect(existsSync(row.file_path)).toBe(true);
    expect(dirname(row.file_path)).toBe(join(app.ctx.settings.STORAGE_DIR, "html", c.user_id, c.id));
    expect(readFileSync(row.file_path, "utf8")).toContain("<h1>Login</h1>");
    expect(row.size_bytes).toBe(statSync(row.file_path).size);
    expect(row.sha256).toHaveLength(64);
    expect(rev.view_url).toBe(`/api/revisions/${row.id}/html`);
    expect(rev.html).toContain("<h1>Login</h1>"); // clients still get it inline
  });

  it("serves the owner the file with sandbox headers", async () => {
    const { user, rev } = await setup();
    const r = await app.client.get(rev.view_url, bearer(user));
    expect(r.status).toBe(200);
    expect(r.headers.get("content-type")).toMatch(/^text\/html/);
    expect(r.headers.get("content-security-policy")).toMatch(/^sandbox/);
    expect(r.headers.get("x-content-type-options")).toBe("nosniff");
    expect(r.headers.get("cache-control")).toContain("no-store");
    expect(await r.text()).toContain("<h1>Login</h1>");
  });

  it("downloads as an attachment named after the chat", async () => {
    const { user, rev } = await setup();
    const r = await app.client.get(rev.download_url, bearer(user));
    expect(r.status).toBe(200);
    expect(r.headers.get("content-disposition")).toBe('attachment; filename="login-A.html"');
  });

  it("zips every revision of a chat", async () => {
    const { user, chat: c } = await setup(2);
    const r = await app.client.get(`/api/chats/${c.id}/download`, bearer(user));
    expect(r.status).toBe(200);
    expect(r.headers.get("content-type")).toBe("application/zip");
    const zip = await JSZip.loadAsync(await r.arrayBuffer());
    expect(Object.keys(zip.files)).toEqual(["login-A.html", "login-B.html"]);
  });

  it("gives strangers 404 and the signed-out 401", async () => {
    const { chat: c, rev } = await setup();
    await third(app);
    const other = await app.token(THIRD, THIRD_PW);
    for (const k of Object.keys(app.client.cookies)) delete app.client.cookies[k];
    expect((await app.client.get(rev.view_url, bearer(other))).status).toBe(404);
    expect((await app.client.get(rev.download_url, bearer(other))).status).toBe(404);
    expect((await app.client.get(`/api/chats/${c.id}/download`, bearer(other))).status).toBe(404);
    expect((await app.client.get("/api/revisions/nope/html", bearer(other))).status).toBe(404);
    expect((await app.client.get(rev.view_url)).status).toBe(401);
  });

  it("lets a shared user read until the share is revoked", async () => {
    const { chat: c, rev } = await setup();
    const tid = await third(app);
    const other = await app.token(THIRD, THIRD_PW);
    // Shared directly: the share routes arrive with the collab module.
    await app.ctx.db.insert(chatShares).values({ chat_id: c.id, user_id: tid, permission: "view", created_by: c.user_id });
    expect((await app.client.get(rev.download_url, bearer(other))).status).toBe(200);
    await app.ctx.db.update(chatShares).set({ revoked_at: new Date() }).where(and(eq(chatShares.chat_id, c.id), isNull(chatShares.revoked_at)));
    expect((await app.client.get(rev.download_url, bearer(other))).status).toBe(404);
  });

  it("lets an admin read any file, and audits it", async () => {
    const { admin, rev } = await setup();
    expect((await app.client.get(rev.view_url, bearer(admin))).status).toBe(200);
    const rows = await app.ctx.db.select().from(auditLogs).where(eq(auditLogs.action, "file.admin_read"));
    expect(rows).toHaveLength(1);
  });

  it("still serves imported rows that keep HTML in the database", async () => {
    app = await testApp();
    const user = await app.token(USER_EMAIL, USER_PW);
    const c = await chat(app, user);
    await app.ctx.db.insert(revisions).values({ id: "legacy-1", chat_id: c.id, label: "A", html: "<p>old</p>", created_by: c.user_id });
    const r = await app.client.get("/api/revisions/legacy-1/download", bearer(user));
    expect(r.status).toBe(200);
    expect(await r.text()).toBe("<p>old</p>");
  });

  it("works with the web app's cookie session", async () => {
    const { rev } = await setup(1, { COOKIE_SECURE: "false" });
    for (const k of Object.keys(app.client.cookies)) delete app.client.cookies[k];
    await app.client.post("/api/auth/login", { email: USER_EMAIL, password: USER_PW, set_cookie: true });
    // The preview frame loads the file with the cookie alone.
    expect((await app.client.get(rev.view_url)).status).toBe(200);
    // State-changing calls with the cookie need the CSRF header.
    const body = { title: "x", project_id: null, input: "prompt" };
    expect((await app.client.post("/api/chats", body)).status).toBe(403);
    expect((await app.client.post("/api/chats", body, { "X-NJ-CSRF": "1" })).status).toBe(200);
    expect((await app.client.post("/api/auth/refresh", undefined, { "X-NJ-CSRF": "1" })).status).toBe(200);
    expect((await app.client.post("/api/auth/logout", undefined, { "X-NJ-CSRF": "1" })).status).toBe(204);
    expect((await app.client.get(rev.view_url)).status).toBe(401);
  });
});
