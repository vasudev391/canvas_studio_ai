import { eq } from "drizzle-orm";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { loginEvents, users } from "@/server/db/schema";
import { ADMIN_EMAIL, ADMIN_PW, bearer, testApp, USER_EMAIL, USER_PW, type TestApp } from "./helpers";

let app: TestApp;
beforeEach(async () => {
  app = await testApp();
});
afterEach(() => app.close());

const disable = (email: string) => app.ctx.db.update(users).set({ status: "disabled" }).where(eq(users.email, email));

describe("auth", () => {
  it("login returns tokens and the user", async () => {
    const r = await app.login(USER_EMAIL, USER_PW);
    expect(r.status).toBe(200);
    const body = await r.json();
    expect(body.access && body.refresh).toBeTruthy();
    expect(body.user).toMatchObject({ email: USER_EMAIL, role: "user", must_change_password: true });
  });

  it("wrong password is 401, and the account locks after 5", async () => {
    for (let i = 0; i < 5; i++) {
      const r = await app.login(USER_EMAIL, "Wrong-pass-123!");
      expect(r.status).toBe(401);
      expect((await r.json()).detail).toBe("Wrong email or password.");
    }
    const r = await app.login(USER_EMAIL, USER_PW);
    expect(r.status).toBe(403);
    expect((await r.json()).detail).toBe("Account locked. Try again in 15 minutes.");
    expect(await app.ctx.db.select().from(loginEvents).where(eq(loginEvents.success, false))).not.toHaveLength(0);
  });

  it("admin tab with a user account is 403", async () => {
    const r = await app.login(USER_EMAIL, USER_PW, true);
    expect(r.status).toBe(403);
    expect((await r.json()).detail).toBe("This account isn't an admin.");
  });

  it("admin signs in on the admin tab", async () => {
    const r = await app.login(ADMIN_EMAIL, ADMIN_PW, true);
    expect(r.status).toBe(200);
    expect((await r.json()).user.role).toBe("super_admin");
  });

  it("a disabled user can't sign in or refresh", async () => {
    const { refresh } = await (await app.login(USER_EMAIL, USER_PW)).json();
    await disable(USER_EMAIL);
    const r = await app.login(USER_EMAIL, USER_PW);
    expect(r.status).toBe(403);
    expect((await r.json()).detail).toBe("This account is disabled. Ask an admin.");
    expect((await app.client.post("/api/auth/refresh", { refresh })).status).toBe(401);
  });

  it("a disabled user's access token stops working", async () => {
    const token = await app.token(USER_EMAIL, USER_PW);
    expect((await app.client.get("/api/me", bearer(token))).status).toBe(200);
    await disable(USER_EMAIL);
    expect((await app.client.get("/api/me", bearer(token))).status).toBe(403);
  });

  it("email is case-insensitive", async () => {
    expect((await app.login("  CatDeo@Gmail.COM ", USER_PW)).status).toBe(200);
  });

  it("refresh rotates the token", async () => {
    const first = (await (await app.login(USER_EMAIL, USER_PW)).json()).refresh;
    const r = await app.client.post("/api/auth/refresh", { refresh: first });
    expect(r.status).toBe(200);
    expect((await r.json()).refresh).not.toBe(first);
    expect((await app.client.post("/api/auth/refresh", { refresh: first })).status).toBe(401);
  });

  it("logout revokes the refresh token", async () => {
    const { refresh } = await (await app.login(USER_EMAIL, USER_PW)).json();
    expect((await app.client.post("/api/auth/logout", { refresh })).status).toBe(204);
    expect((await app.client.post("/api/auth/refresh", { refresh })).status).toBe(401);
  });

  it("change password checks the rule, the current password, and ends other sessions", async () => {
    const token = await app.token(USER_EMAIL, USER_PW);
    const { refresh } = await (await app.login(USER_EMAIL, USER_PW)).json();
    let r = await app.client.post("/api/auth/change-password", { current: USER_PW, new: "short" }, bearer(token));
    expect(r.status).toBe(422);
    expect((await r.json()).detail).toContain("10 characters");
    r = await app.client.post("/api/auth/change-password", { current: "nope", new: "Brand-new-pass1" }, bearer(token));
    expect(r.status).toBe(422); // not 401: the app would read 401 as "session expired"
    expect((await r.json()).detail).toBe("Your current password is wrong.");
    r = await app.client.post("/api/auth/change-password", { current: USER_PW, new: "Brand-new-pass1" }, bearer(token));
    expect(r.status).toBe(200);
    const fresh = await r.json();
    expect(fresh.user.must_change_password).toBe(false);
    expect((await app.client.post("/api/auth/refresh", { refresh })).status).toBe(401); // old sessions end
    expect((await app.client.post("/api/auth/refresh", { refresh: fresh.refresh })).status).toBe(200); // this one goes on
    const me = (await (await app.login(USER_EMAIL, "Brand-new-pass1")).json()).user;
    expect(me.must_change_password).toBe(false);
  });

  it("/api/me without a token is 401", async () => {
    const r = await app.client.get("/api/me");
    expect(r.status).toBe(401);
    expect((await r.json()).detail).toBe("Please sign in.");
  });

  it("a body that fails validation gets a readable 422", async () => {
    const r = await app.client.post("/api/auth/login", { email: USER_EMAIL });
    expect(r.status).toBe(422);
    expect((await r.json()).detail).toMatch(/^Check password: /);
  });
});

describe("cookie session for the web app", () => {
  it("login with set_cookie sets httpOnly cookies; writes need the CSRF header; logout clears them", async () => {
    const plain = await app.login(USER_EMAIL, USER_PW);
    expect(plain.headers.getSetCookie()).toEqual([]); // other clients get no cookie
    const r = await app.client.post("/api/auth/login", { email: USER_EMAIL, password: USER_PW, set_cookie: true });
    const access = r.headers.getSetCookie().find((c) => c.startsWith("nj_access="))!;
    expect(access).toContain("HttpOnly");
    expect(access).toContain("Path=/api;");
    expect(access).toContain("SameSite=Lax");
    expect(access).toContain("Secure");
    expect((await app.client.get("/api/me")).status).toBe(200);
    // A write with the cookie but without the CSRF header is refused.
    expect((await app.client.post("/api/auth/change-password", { current: USER_PW, new: "Brand-new-pass1" })).status).toBe(403);
    expect((await app.client.post("/api/auth/refresh", undefined, { "X-NJ-CSRF": "1" })).status).toBe(200);
    expect((await app.client.post("/api/auth/logout", undefined, { "X-NJ-CSRF": "1" })).status).toBe(204);
    expect((await app.client.get("/api/me")).status).toBe(401);
  });
});
