import { eq } from "drizzle-orm";
import { afterEach, describe, expect, it } from "vitest";
import { checkPasswordRule, normalizeEmail, verifyPassword } from "@/server/auth/passwords";
import { usagePlans, users } from "@/server/db/schema";
import { seed } from "@/server/seed";
import { ADMIN_EMAIL, ADMIN_PW, testApp, USER_EMAIL, type TestApp } from "./helpers";

let app: TestApp | undefined;
afterEach(async () => {
  await app?.close();
  app = undefined;
});

describe("seed", () => {
  it("creates the default accounts and plan once", async () => {
    app = await testApp();
    await seed(app.ctx); // second run
    expect(await app.ctx.db.select().from(users)).toHaveLength(2);
    const [admin] = await app.ctx.db.select().from(users).where(eq(users.email, ADMIN_EMAIL));
    expect(admin).toMatchObject({ role: "super_admin", status: "active", must_change_password: true });
    expect(await verifyPassword(ADMIN_PW, admin.password_hash)).toBe(true);
    const [user] = await app.ctx.db.select().from(users).where(eq(users.email, USER_EMAIL));
    expect(user.role).toBe("user");
    const plans = await app.ctx.db.select().from(usagePlans);
    expect(plans).toHaveLength(1);
    expect(plans[0]).toMatchObject({ monthly_generations: 100, daily_generations: 20, max_upload_mb: 25, is_default: true });
  });

  it("creates no accounts without passwords", async () => {
    app = await testApp({ DEFAULT_ADMIN_PASSWORD: "", DEFAULT_USER_PASSWORD: "" });
    expect(await app.ctx.db.select().from(users)).toEqual([]);
  });

  it("verifies a password hash made by the FastAPI backend (argon2-cffi)", async () => {
    // hash of the test password "Test-User-Pass1!" made by Python's argon2.PasswordHasher()
    const pythonHash = "$argon2id$v=19$m=65536,t=3,p=4$5bmHMFNsP8j738lje+HB+Q$eJakB3y47Lsj7cg51/Vi6kr7UGry/78rzfe46Ne7S9Q";
    expect(await verifyPassword("Test-User-Pass1!", pythonHash)).toBe(true);
  });
});

describe("password helpers", () => {
  it("normalises email", () => expect(normalizeEmail("  JohnDeo@Gmail.com ")).toBe("johndeo@gmail.com"));
  it("enforces the password rule", () => {
    expect(checkPasswordRule("short1!")).not.toBeNull();
    expect(checkPasswordRule("Longpassword1")).not.toBeNull(); // no symbol
    expect(checkPasswordRule("Longpassword!")).not.toBeNull(); // no digit
    expect(checkPasswordRule("Longpass1!x")).toBeNull();
  });
});
