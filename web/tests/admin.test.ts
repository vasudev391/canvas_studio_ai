import { and, eq } from "drizzle-orm";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { hashPassword } from "@/server/auth/passwords";
import { auditLogs, chats, emailOutbox, messages, usageEvents, userLimits, users } from "@/server/db/schema";
import { starts } from "@/server/limits";
import { ADMIN_EMAIL, ADMIN_PW, bearer, testApp, USER_EMAIL, USER_PW, type TestApp } from "./helpers";
import { userId } from "./studio-helpers";
import { insertRow } from "@/server/db/rows";

let app: TestApp;
let admin: string;
beforeEach(async () => {
  app = await testApp();
  admin = await app.token(ADMIN_EMAIL, ADMIN_PW, true);
});
afterEach(() => app.close());

const as = (token: string) => bearer(token);
const get = (path: string, token = admin) => app.client.get(path, as(token)).then((r) => r.json());
const post = (path: string, body?: unknown, token = admin) => app.client.post(path, body, as(token));
const actions = async () => new Set((await app.ctx.db.select().from(auditLogs)).map((a) => a.action));

async function pending(email = "vrushti@njgroup.in", name = "Vrushti Bhatt"): Promise<string> {
  const u = await insertRow(app.ctx.db, users, { email, name, password_hash: await hashPassword("Pending-pass1!"), status: "pending" });
  return u.id;
}

async function makeAdmin(email = "abhishek@njgroup.in", role = "admin") {
  await app.ctx.db.insert(users).values({ email, name: "Abhishek", password_hash: await hashPassword("Admin-pass-12!"), status: "active", role });
}

async function chatWithPrompt(uid: string, prompt = "Make a loan form", title = "Loan") {
  const c = await insertRow(app.ctx.db, chats, { user_id: uid, title });
  await app.ctx.db.insert(messages).values([
    { chat_id: c.id, sender: "user", text: prompt },
    { chat_id: c.id, sender: "ai", text: "Done" },
  ]);
  return c.id;
}

describe("admin users", () => {
  it("gives a plain user 403", async () => {
    const user = await app.token(USER_EMAIL, USER_PW);
    for (const path of ["/api/admin/overview", "/api/admin/users", "/api/admin/prompts", "/api/admin/audit"]) {
      expect((await app.client.get(path, as(user))).status).toBe(403);
    }
  });

  it("filters the user list", async () => {
    await pending();
    const r = await app.client.get("/api/admin/users?status=pending", as(admin));
    expect(r.status).toBe(200);
    const body = await r.json();
    expect(body.total).toBe(1);
    expect(body.items[0]).toMatchObject({ email: "vrushti@njgroup.in", month_limit: 100 });
    expect((await get("/api/admin/users?q=CAT")).items.map((u: { email: string }) => u.email)).toEqual([USER_EMAIL]);
    expect((await app.client.get("/api/admin/users?size=500", as(admin))).status).toBe(422);
  });

  it("approves a pending user, queues the email and audits it", async () => {
    const uid = await pending();
    const r = await post(`/api/admin/users/${uid}/approve`);
    expect(r.status).toBe(200);
    expect((await r.json()).status).toBe("active");
    const mail = await app.ctx.db.select().from(emailOutbox);
    expect(mail).toHaveLength(1);
    expect(mail[0]).toMatchObject({ to_email: "vrushti@njgroup.in", template: "approved" });
    const audit = await app.ctx.db.select().from(auditLogs).where(and(eq(auditLogs.action, "user.approve"), eq(auditLogs.target_id, uid)));
    expect(audit).toHaveLength(1);
  });

  it("queues an email on reject", async () => {
    const uid = await pending();
    expect((await (await post(`/api/admin/users/${uid}/reject`)).json()).status).toBe("rejected");
    expect((await app.ctx.db.select().from(emailOutbox)).map((m) => m.template)).toEqual(["rejected"]);
  });

  it("revokes sessions on disable, and enable restores", async () => {
    const refresh = (await (await app.login(USER_EMAIL, USER_PW)).json()).refresh;
    const uid = await userId(app, USER_EMAIL);
    expect((await (await post(`/api/admin/users/${uid}/disable`)).json()).status).toBe("disabled");
    expect((await app.client.post("/api/auth/refresh", { refresh })).status).toBe(401);
    expect((await (await post(`/api/admin/users/${uid}/enable`)).json()).status).toBe("active");
    expect((await app.login(USER_EMAIL, USER_PW)).status).toBe(200);
  });

  it("won't remove the last super admin", async () => {
    const uid = await userId(app, ADMIN_EMAIL);
    const r = await post(`/api/admin/users/${uid}/disable`);
    expect(r.status).toBe(422);
    expect((await r.json()).detail).toBe("There must be at least one active super admin.");
    expect((await app.client.patch(`/api/admin/users/${uid}`, { role: "user" }, as(admin))).status).toBe(422);
  });

  it("lets only a super admin change roles and settings", async () => {
    await makeAdmin();
    const token = await app.token("abhishek@njgroup.in", "Admin-pass-12!", true);
    const uid = await userId(app, USER_EMAIL);
    expect((await app.client.patch(`/api/admin/users/${uid}`, { role: "admin" }, as(token))).status).toBe(403);
    expect((await app.client.put("/api/admin/settings", { signup_open: true }, as(token))).status).toBe(403);
    expect((await post(`/api/admin/users/${await userId(app, ADMIN_EMAIL)}/disable`, undefined, token)).status).toBe(403);
    const r = await app.client.patch(`/api/admin/users/${uid}`, { role: "admin" }, as(admin));
    expect(r.status).toBe(200);
    expect((await r.json()).role).toBe("admin");
    const s = await app.client.put("/api/admin/settings", { signup_open: true, allowed_domains: [" @NJGroup.in", "njgroup.in"], retention_days: 90 }, as(admin));
    expect(s.status).toBe(200);
    expect((await get("/api/admin/settings")).allowed_domains).toEqual(["njgroup.in"]);
  });

  it("resets a password to a temporary one that must be changed", async () => {
    const uid = await userId(app, USER_EMAIL);
    const temp = (await (await post(`/api/admin/users/${uid}/reset-password`)).json()).temp_password;
    expect((await app.login(USER_EMAIL, USER_PW)).status).toBe(401);
    const r = await app.login(USER_EMAIL, temp);
    expect(r.status).toBe(200);
    expect((await r.json()).user.must_change_password).toBe(true);
  });

  it("sets limits, tops up and resets today", async () => {
    const user = await app.token(USER_EMAIL, USER_PW);
    const uid = await userId(app, USER_EMAIL);
    expect((await app.client.put(`/api/admin/users/${uid}/limits`, { monthly_override: 10, daily_override: 2 }, as(admin))).status).toBe(200);
    const at = new Date(Date.now() - 60_000);
    await app.ctx.db.insert(usageEvents).values([0, 1].map(() => ({ user_id: uid, kind: "generate", success: true, created_at: at })));
    const usage = await get("/api/me/usage", user);
    expect([usage.day_used, usage.day_limit, usage.month_limit]).toEqual([2, 2, 10]);
    expect((await post(`/api/admin/users/${uid}/reset-today`)).status).toBe(204);
    expect((await get("/api/me/usage", user)).day_used).toBe(0);
    expect((await post(`/api/admin/users/${uid}/topups`, { extra_generations: 5, reason: "demo day" })).status).toBe(200);
    expect((await get("/api/me/usage", user)).month_limit).toBe(15);
    const detail = await get(`/api/admin/users/${uid}`);
    expect(detail.limits.monthly_override).toBe(10);
    expect(detail.usage.month_limit).toBe(15);
    expect(detail.limits.topups[0].reason).toBe("demo day");
    const done = await actions();
    for (const a of ["limits.set", "limits.reset_today", "limits.topup"]) expect(done).toContain(a);
  });

  it("keeps limit fields that weren't sent", async () => {
    const uid = await userId(app, USER_EMAIL);
    await app.client.put(`/api/admin/users/${uid}/limits`, { allowed_provider_ids: ["p1"] }, as(admin));
    await app.client.put(`/api/admin/users/${uid}/limits`, { monthly_override: 50, daily_override: null }, as(admin));
    const [lim] = await app.ctx.db.select().from(userLimits).where(eq(userLimits.user_id, uid));
    expect(lim.allowed_provider_ids).toEqual(["p1"]);
    expect(lim.monthly_override).toBe(50);
  });

  it("shows and audits the allowed models", async () => {
    const uid = await userId(app, USER_EMAIL);
    expect((await get(`/api/admin/users/${uid}`)).limits.allowed_provider_ids).toBeNull();
    await app.client.put(`/api/admin/users/${uid}/limits`, { allowed_provider_ids: ["p1"] }, as(admin));
    await app.client.put(`/api/admin/users/${uid}/limits`, { allowed_provider_ids: null }, as(admin));
    expect((await get(`/api/admin/users/${uid}`)).limits.allowed_provider_ids).toBeNull();
    const sets = await app.ctx.db.select().from(auditLogs).where(eq(auditLogs.action, "limits.set"));
    expect(sets.map((a) => a.before_json?.allowed_provider_ids)).toContainEqual(["p1"]);
  });

  it("gives 404 for an unknown user", async () => {
    expect((await app.client.get("/api/admin/users/nope", as(admin))).status).toBe(404);
  });
});

describe("admin history", () => {
  it("audits viewing a user's chats", async () => {
    const uid = await userId(app, USER_EMAIL);
    await chatWithPrompt(uid);
    const r = await app.client.get(`/api/admin/users/${uid}/chats`, as(admin));
    expect(r.status).toBe(200);
    expect((await r.json()).items[0].title).toBe("Loan");
    const audit = await app.ctx.db.select().from(auditLogs).where(and(eq(auditLogs.action, "user.view_history"), eq(auditLogs.target_id, uid)));
    expect(audit).toHaveLength(1);
  });

  it("searches prompts", async () => {
    const uid = await userId(app, USER_EMAIL);
    await chatWithPrompt(uid, "Make a loan form");
    await chatWithPrompt(uid, "Dashboard for SIP");
    const r = await get("/api/admin/prompts?q=loan");
    expect(r.total).toBe(1);
    expect(r.items[0]).toMatchObject({ text: "Make a loan form", user_email: USER_EMAIL, chat_title: "Loan" });
    expect((await get(`/api/admin/prompts?user=${uid}`)).total).toBe(2);
  });

  it("filters prompts by IST day", async () => {
    const uid = await userId(app, USER_EMAIL);
    const c = await insertRow(app.ctx.db, chats, { user_id: uid, title: "Night" });
    // 00:10 IST on 5 Dec = 18:40 UTC on 4 Dec
    await app.ctx.db.insert(messages).values({ chat_id: c.id, sender: "user", text: "late prompt", created_at: new Date("2026-12-04T18:40:00Z") });
    expect((await get("/api/admin/prompts?from=2026-12-05&to=2026-12-05")).total).toBe(1);
    expect((await app.client.get("/api/admin/prompts?from=yesterday", as(admin))).status).toBe(422);
  });

  it("lists login history and the audit log", async () => {
    const uid = await userId(app, USER_EMAIL);
    await app.login(USER_EMAIL, "Wrong-pass-123!");
    expect((await get(`/api/admin/users/${uid}/logins`)).items[0].success).toBe(false);
    await post(`/api/admin/users/${uid}/disable`);
    const audit = await get("/api/admin/audit?action=user.disable");
    expect(audit.total).toBe(1);
    expect(audit.items[0]).toMatchObject({ actor_email: ADMIN_EMAIL, target_label: USER_EMAIL });
  });

  it("lists each chat's latest design, for one user and for everyone", async () => {
    const uid = await userId(app, USER_EMAIL);
    const user = await app.token(USER_EMAIL, USER_PW);
    const { fakeLlm, provider, chat } = await import("./studio-helpers");
    app.ctx.llm = fakeLlm();
    const pid = await provider(app, admin);
    const c = await chat(app, user);
    for (let i = 0; i < 2; i++) await app.client.post("/api/generate-ui", { chat_id: c.id, prompt: "x", provider_id: pid }, as(user));
    const mine = await get(`/api/admin/users/${uid}/designs`);
    expect(mine.total).toBe(1);
    expect(mine.items[0]).toMatchObject({ chat_id: c.id, label: "B", user_email: USER_EMAIL });
    expect(mine.items[0].view_url).toMatch(/^\/api\/revisions\/.+\/html$/);
    expect((await get("/api/admin/designs")).total).toBe(1);
    expect(await actions()).toContain("designs.view");
  });
});

describe("admin overview and plans", () => {
  it("counts the overview", async () => {
    const uid = await userId(app, USER_EMAIL);
    await app.token(USER_EMAIL, USER_PW);
    await pending();
    await app.ctx.db.insert(usageEvents).values([
      { user_id: uid, kind: "generate", success: true, model: "qwen3", seconds: 10, created_at: new Date(Date.now() - 5 * 60_000) },
      { user_id: uid, kind: "generate", success: false, model: "qwen3", seconds: 2, error: "timeout", created_at: new Date(Date.now() - 4 * 60_000) },
    ]);
    const o = await get("/api/admin/overview?days=30");
    expect([o.gens_today, o.gens_month, o.pending, o.success_rate]).toEqual([1, 1, 1, 0.5]);
    expect(o.active_today).toBeGreaterThanOrEqual(1);
    expect(o.daily).toHaveLength(30);
    expect(o.daily.at(-1).count).toBe(1);
    expect(o.top_users[0].email).toBe(USER_EMAIL);
    expect(o.top_models[0].model).toBe("qwen3");
    expect(o.recent_failures[0].error).toBe("timeout");
  });

  it("counts an event just after IST midnight as today", async () => {
    const uid = await userId(app, USER_EMAIL);
    const midnight = starts(new Date(), "Asia/Kolkata").day;
    await app.ctx.db.insert(usageEvents).values({ user_id: uid, kind: "generate", success: true, created_at: new Date(midnight.getTime() + 60_000) });
    const o = await get("/api/admin/overview?days=7");
    expect(o.gens_today).toBe(1);
    expect(o.daily.at(-1).count).toBe(1);
  });

  it("reads and updates plans", async () => {
    const plans = await get("/api/admin/plans");
    const r = await app.client.put(
      "/api/admin/plans",
      [{ id: plans[0].id, name: "Default", monthly_generations: 150, daily_generations: 30, max_upload_mb: 25, is_default: true }],
      as(admin),
    );
    expect(r.status).toBe(200);
    expect((await r.json())[0].monthly_generations).toBe(150);
    const two = await app.client.put(
      "/api/admin/plans",
      [
        { name: "A", monthly_generations: 1, daily_generations: 1, max_upload_mb: 1, is_default: true },
        { name: "B", monthly_generations: 1, daily_generations: 1, max_upload_mb: 1, is_default: true },
      ],
      as(admin),
    );
    expect(two.status).toBe(422);
  });
});
