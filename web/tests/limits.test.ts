import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { usageEvents, usageTopups, userLimits } from "@/server/db/schema";
import * as limits from "@/server/limits";
import { bearer, testApp, USER_EMAIL, USER_PW, type TestApp } from "./helpers";
import { userId } from "./studio-helpers";

const NOW = new Date("2026-12-10T06:00:00Z"); // 11:30 IST, 10 Dec
const HOUR = 3_600_000;

let app: TestApp;
let u: { id: string };
beforeEach(async () => {
  app = await testApp();
  u = { id: await userId(app, USER_EMAIL) };
});
afterEach(() => app.close());

const events = (n: number, at: Date, success = true, kind = "generate") =>
  app.ctx.db.insert(usageEvents).values(Array.from({ length: n }, () => ({ user_id: u.id, kind, success, created_at: at })));

describe("limits", () => {
  it("refuses at the daily cap with 'today' wording", async () => {
    await events(20, new Date(NOW.getTime() - HOUR));
    await expect(limits.check(app.ctx, u, NOW)).rejects.toMatchObject({
      status: 429,
      detail: "You've used 20 of 20 generations today. Ask an admin for more.",
    });
  });

  it("refuses at the monthly cap, and a top-up lifts it", async () => {
    await events(100, new Date("2026-12-02T06:00:00Z"));
    await expect(limits.check(app.ctx, u, NOW)).rejects.toMatchObject({
      detail: "You've used 100 of 100 generations this month. Ask an admin for more.",
    });
    await app.ctx.db.insert(usageTopups).values({ user_id: u.id, month: "2026-12", extra_generations: 5 });
    await limits.check(app.ctx, u, NOW);
    expect((await limits.usageFor(app.ctx, u, NOW)).month_limit).toBe(105);
    await events(5, new Date(NOW.getTime() - HOUR));
    await expect(limits.check(app.ctx, u, NOW)).rejects.toMatchObject({ status: 429 });
  });

  it("doesn't count failed or test events", async () => {
    await events(30, new Date(NOW.getTime() - HOUR), false);
    await events(30, new Date(NOW.getTime() - HOUR), true, "test");
    const s = await limits.usageFor(app.ctx, u, NOW);
    expect([s.day_used, s.month_used]).toEqual([0, 0]);
  });

  it("starts the day at midnight IST", async () => {
    await events(1, new Date("2026-12-09T18:29:00Z")); // 23:59 IST, 9 Dec
    await events(1, new Date("2026-12-09T18:31:00Z")); // 00:01 IST, 10 Dec
    const s = await limits.usageFor(app.ctx, u, NOW);
    expect(s.day_used).toBe(1);
    expect(s.month_used).toBe(2);
  });

  it("starts the month at midnight IST", async () => {
    await events(1, new Date("2026-11-30T18:29:00Z")); // 23:59 IST, 30 Nov
    expect((await limits.usageFor(app.ctx, u, NOW)).month_used).toBe(0);
  });

  it("applies overrides, and reset-today clears the day", async () => {
    await app.ctx.db.insert(userLimits).values({ user_id: u.id, monthly_override: 10, daily_override: 3 });
    await events(3, new Date(NOW.getTime() - HOUR));
    const s = await limits.usageFor(app.ctx, u, NOW);
    expect([s.month_limit, s.day_limit, s.day_used]).toEqual([10, 3, 3]);
    await expect(limits.check(app.ctx, u, NOW)).rejects.toMatchObject({ status: 429 });
    await limits.resetToday(app.ctx, u, NOW);
    expect((await limits.usageFor(app.ctx, u, NOW)).day_used).toBe(0);
    await limits.check(app.ctx, u, NOW);
  });

  it("records an event and /api/me/usage reports it", async () => {
    await limits.record(app.ctx, u, { kind: "generate", provider_id: null, model: "qwen", success: true });
    const r = await app.client.get("/api/me/usage", bearer(await app.token(USER_EMAIL, USER_PW)));
    expect(r.status).toBe(200);
    expect(await r.json()).toMatchObject({ month_used: 1, month_limit: 100, day_used: 1, day_limit: 20 });
  });
});
