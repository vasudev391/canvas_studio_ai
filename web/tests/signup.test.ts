import { eq } from "drizzle-orm";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { appSettings, attachments, chats, emailOutbox, messages, users } from "@/server/db/schema";
import { sendPending } from "@/server/email";
import { runJobs } from "@/server/jobs";
import { purgeOld } from "@/server/retention";
import { ADMIN_EMAIL, ADMIN_PW, bearer, testApp, USER_EMAIL, type TestApp } from "./helpers";
import { userId } from "./studio-helpers";
import { insertRow } from "@/server/db/rows";

const FORM = { name: "Vrushti Bhatt", email: "Vrushti@NJGroup.in", password: "Signup-pass-1!", department: "IT", reason: "Hackathon team" };
const DAY = 86_400_000;

let app: TestApp;
beforeEach(async () => {
  app = await testApp();
});
afterEach(() => app.close());

const open = (domains: string[] = []) =>
  app.ctx.db.insert(appSettings).values([
    { key: "signup_open", value_json: true },
    { key: "allowed_domains", value_json: domains },
  ]);
const signup = (body: Record<string, unknown> = FORM) => app.client.post("/api/auth/signup", body);

describe("sign-up", () => {
  it("creates a pending user who can't sign in yet", async () => {
    await open();
    const r = await signup();
    expect(r.status).toBe(202);
    expect((await r.json()).detail).toBe("Thanks. An admin will review your request and email you.");
    const [u] = await app.ctx.db.select().from(users).where(eq(users.email, "vrushti@njgroup.in"));
    expect(u).toMatchObject({ status: "pending", role: "user", reason: "Hackathon team" });
    expect((await (await app.login("vrushti@njgroup.in", FORM.password)).json()).detail).toBe("Your account is waiting for admin approval.");
  });

  it("tells the sign-up page whether it's open and which domains it takes", async () => {
    const closed = await app.client.get("/api/auth/signup");
    expect(closed.status).toBe(200);
    expect(await closed.json()).toEqual({ open: false, allowed_domains: [] });
    await open(["njgroup.in"]);
    expect(await (await app.client.get("/api/auth/signup")).json()).toEqual({ open: true, allowed_domains: ["njgroup.in"] });
  });

  it("is closed by default", async () => {
    const r = await signup();
    expect(r.status).toBe(403);
    expect((await r.json()).detail).toBe("Sign-up is closed. Ask an admin for an account.");
  });

  it("keeps to the allowed domains", async () => {
    await open(["njindiainvest.com"]);
    const r = await signup();
    expect(r.status).toBe(422);
    expect((await r.json()).detail).toBe("Use your work email (njindiainvest.com).");
  });

  it("checks the password rule and duplicate emails", async () => {
    await open();
    expect((await signup({ ...FORM, password: "short" })).status).toBe(422);
    expect((await signup({ ...FORM, email: USER_EMAIL })).status).toBe(409);
  });

  it("emails the admins, who see the request", async () => {
    await open();
    await signup();
    const mails = await app.ctx.db.select().from(emailOutbox).where(eq(emailOutbox.template, "signup_pending"));
    expect(mails.length).toBeGreaterThan(0);
    expect(mails.every((m) => m.payload_json.email === "vrushti@njgroup.in")).toBe(true);
    const admin = await app.token(ADMIN_EMAIL, ADMIN_PW, true);
    const items = (await (await app.client.get("/api/admin/users?status=pending", bearer(admin))).json()).items;
    expect(items[0].reason).toBe("Hackathon team");
  });
});

describe("email outbox", () => {
  it("sends through the sender and marks it sent", async () => {
    await app.ctx.db.insert(emailOutbox).values({ to_email: "a@njgroup.in", template: "approved", payload_json: { name: "A" } });
    app.ctx.settings = { ...app.ctx.settings, SMTP_HOST: "smtp.njgroup.in" };
    const sent: string[][] = [];
    expect(await sendPending(app.ctx, async (to, subject, body) => void sent.push([to, subject, body]))).toBe(1);
    expect(sent[0][0]).toBe("a@njgroup.in");
    expect(sent[0][1].toLowerCase()).toContain("approved");
    expect(sent[0][2]).toContain("Hi A,");
    expect((await app.ctx.db.select().from(emailOutbox))[0].status).toBe("sent");
  });

  it("retries a failing send, then gives up", async () => {
    await app.ctx.db.insert(emailOutbox).values({ to_email: "a@njgroup.in", template: "approved" });
    app.ctx.settings = { ...app.ctx.settings, SMTP_HOST: "smtp.njgroup.in" };
    const fail = async () => {
      throw new Error("relay down");
    };
    expect(await sendPending(app.ctx, fail, 2)).toBe(0);
    expect((await app.ctx.db.select().from(emailOutbox))[0]).toMatchObject({ status: "queued", attempts: 1 });
    await sendPending(app.ctx, fail, 2);
    expect((await app.ctx.db.select().from(emailOutbox))[0]).toMatchObject({ status: "failed", attempts: 2 });
  });

  it("leaves mail queued without SMTP settings", async () => {
    await app.ctx.db.insert(emailOutbox).values({ to_email: "a@njgroup.in", template: "approved" });
    expect(await sendPending(app.ctx)).toBe(0);
    expect((await app.ctx.db.select().from(emailOutbox))[0].status).toBe("queued");
  });
});

describe("retention", () => {
  it("purges old messages and uploads", async () => {
    const uid = await userId(app, USER_EMAIL);
    const c = await insertRow(app.ctx.db, chats, { user_id: uid, title: "Old" });
    const longAgo = new Date(Date.now() - 200 * DAY);
    const old = await insertRow(app.ctx.db, messages, { chat_id: c.id, sender: "user", text: "old", created_at: longAgo });
    await app.ctx.db.insert(messages).values({ chat_id: c.id, sender: "user", text: "new" });
    await app.ctx.db.insert(attachments).values({ message_id: old.id, user_id: uid, file_name: "old.pdf", created_at: longAgo });
    expect(await purgeOld(app.ctx, 180)).toBe(2);
    expect((await app.ctx.db.select().from(messages)).map((m) => m.text)).toEqual(["new"]);
    expect(await app.ctx.db.select().from(attachments)).toEqual([]);
  });

  it("runs as part of the background jobs with the admin's retention setting", async () => {
    const uid = await userId(app, USER_EMAIL);
    const c = await insertRow(app.ctx.db, chats, { user_id: uid, title: "Old" });
    await app.ctx.db.insert(messages).values({ chat_id: c.id, sender: "user", text: "40 days", created_at: new Date(Date.now() - 40 * DAY) });
    expect(await runJobs(app.ctx)).toEqual({ sent: 0, removed: 0 });
    await app.ctx.db.insert(appSettings).values({ key: "retention_days", value_json: 30 });
    expect(await runJobs(app.ctx)).toEqual({ sent: 0, removed: 1 });
  });
});
