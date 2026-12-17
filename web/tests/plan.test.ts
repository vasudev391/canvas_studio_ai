/** Plan before building: the model summarises the request and attachments and asks
 * questions. Nothing is generated until the owner approves. */
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { eq } from "drizzle-orm";
import { createCtx } from "@/server/app";
import { llmProviders, usageEvents } from "@/server/db/schema";
import { decrypt } from "@/server/llm/secrets";
import { seed } from "@/server/seed";
import { ADMIN_EMAIL, ADMIN_PW, bearer, testApp, testSettings, USER_EMAIL, USER_PW, type TestApp } from "./helpers";
import { chat, fakeLlm, HTML_ANSWER, provider } from "./studio-helpers";

const PNG = "data:image/png;base64,iVBORw0KGgo=";
const PLAN = {
  summary: "A loan-against-funds form for partners.",
  from_images: "Blue header, amount card, tenure chips, Continue button.",
  screens: [{ name: "Loan form", purpose: "Pick amount and tenure" }],
  approach: "Single scrolling form with a sticky Continue button.",
  questions: [
    { question: "Which platform first?", options: ["Mobile", "Web", "Both"] },
    { question: "Show EMI live?", options: ["Yes", "No"] },
  ],
};

type Part = { type: string; text?: string };

let app: TestApp;
let admin: string;
let user: string;
beforeEach(async () => {
  app = await testApp();
  admin = await app.token(ADMIN_EMAIL, ADMIN_PW, true);
  user = await app.token(USER_EMAIL, USER_PW);
});
afterEach(() => app.close());

async function vision() {
  const pid = await provider(app, admin);
  const r = await app.client.patch(
    `/api/llm/providers/${pid}`,
    { name: "Qwen VL", kind: "vllm", base_url: "http://qwen:8000/v1", model: "qwen-vl", vision: true },
    bearer(admin),
  );
  expect(r.status).toBe(200);
  return pid;
}

const plan = (token: string, chatId: string) =>
  app.client.post(
    "/api/plan-ui",
    {
      chat_id: chatId,
      prompt: "Build the loan screen",
      files: [
        { name: "screen.png", mime: "image/png", data_url: PNG },
        { name: "srs.txt", mime: "text/plain", text: "S1 Loan form: amount, tenure, EMI." },
      ],
    },
    bearer(token),
  );

describe("plan first", () => {
  it("summarises and asks without building", async () => {
    const fake = fakeLlm([JSON.stringify(PLAN)]);
    app.ctx.llm = fake;
    await vision();
    const c = await chat(app, user);
    const r = await plan(user, c.id);
    expect(r.status, await r.clone().text()).toBe(200);
    const p = (await r.json()).plan;
    expect(p.summary).toBe(PLAN.summary);
    expect(p.questions[0]).toEqual({ question: "Which platform first?", options: ["Mobile", "Web", "Both"] });
    expect(p.status).toBe("waiting");

    const sent = fake.calls[0];
    expect(sent[0].content).toContain("Do not design yet");
    const parts = sent[1].content as Part[];
    expect(parts.some((x) => x.type === "image_url")).toBe(true);
    expect(parts[0].text).toContain("S1 Loan form");

    const full = await (await app.client.get(`/api/chats/${c.id}`, bearer(user))).json();
    expect(full.revisions).toEqual([]);
    expect(full.messages.map((m: { sender: string }) => m.sender)).toEqual(["user", "ai"]);
    expect(full.messages[1].plan.status).toBe("waiting");
    expect((await app.ctx.db.select().from(usageEvents)).map((e) => e.kind)).toEqual(["plan"]);
  });

  it("gives a clear error when the plan isn't JSON", async () => {
    app.ctx.llm = fakeLlm(["Sure! Here is my plan in words."]);
    await provider(app, admin);
    const c = await chat(app, user);
    const r = await plan(user, c.id);
    expect(r.status).toBe(502);
    expect((await r.json()).detail).toBe("The model didn't send a plan. Try again, or turn off Plan first.");
  });

  it("builds on approval with the answers and the original files", async () => {
    const fake = fakeLlm([JSON.stringify(PLAN), HTML_ANSWER]);
    app.ctx.llm = fake;
    await vision();
    const c = await chat(app, user);
    const planId = (await (await plan(user, c.id)).json()).message_id;
    const r = await app.client.post("/api/generate-ui", { chat_id: c.id, prompt: "", plan_message_id: planId, answers: ["Mobile", "Yes"] }, bearer(user));
    expect(r.status, await r.clone().text()).toBe(200);
    expect((await r.json()).revision.id).toBe("A");

    const parts = fake.calls[1][1].content as Part[];
    const text = parts[0].text!;
    expect(text).toContain("Build the loan screen");
    expect(text).toContain("Which platform first? → Mobile");
    expect(text).toContain("Single scrolling form");
    expect(text).toContain("S1 Loan form");
    expect(parts.some((x) => x.type === "image_url")).toBe(true);

    const msgs = (await (await app.client.get(`/api/chats/${c.id}`, bearer(user))).json()).messages;
    expect(msgs[1].plan.status).toBe("approved");
    expect(msgs[1].plan.answers).toEqual(["Mobile", "Yes"]);

    const again = await app.client.post("/api/generate-ui", { chat_id: c.id, prompt: "", plan_message_id: planId }, bearer(user));
    expect(again.status).toBe(409);
    expect((await again.json()).detail).toBe("This plan was already built.");
  });

  it("won't approve someone else's plan", async () => {
    app.ctx.llm = fakeLlm([JSON.stringify(PLAN)]);
    await provider(app, admin);
    const c = await chat(app, user);
    const planId = (await (await plan(user, c.id)).json()).message_id;
    const other = await chat(app, admin);
    const r = await app.client.post("/api/generate-ui", { chat_id: other.id, prompt: "", plan_message_id: planId }, bearer(admin));
    expect(r.status).toBe(404);
  });
});

describe("model from .env", () => {
  const env = {
    LLM_DISPLAY_NAME: "Qwen on NJ server",
    LLM_PROVIDER: "vllm",
    LLM_API_URL: "http://10.0.0.5:8000/v1",
    LLM_MODEL: "Qwen/Qwen2.5-VL-7B-Instruct",
    LLM_API_KEY: "sk-env",
    LLM_READS_IMAGES: "true", // a VL model
  };

  it("is created from the env file, reads images, and updates on the next start", async () => {
    const ctx = await createCtx(testSettings(env), () => new Date());
    try {
      const [p] = await ctx.db.select().from(llmProviders);
      expect([p.name, p.kind, p.base_url, p.model, p.is_active]).toEqual(["Qwen on NJ server", "vllm", "http://10.0.0.5:8000/v1", "Qwen/Qwen2.5-VL-7B-Instruct", true]);
      expect(p.settings_json).toMatchObject({ vision: true, source: "env" });
      expect(decrypt(p.api_key_encrypted, ctx.settings.JWT_SECRET)).toBe("sk-env");

      ctx.settings = testSettings({ ...env, LLM_MODEL: "qwen3-vl", LLM_READS_IMAGES: "false" });
      await seed(ctx);
      const rows = await ctx.db.select().from(llmProviders);
      expect(rows).toHaveLength(1);
      expect(rows[0].model).toBe("qwen3-vl");
      expect(rows[0].settings_json).toMatchObject({ vision: false });
    } finally {
      await ctx.close();
    }
  });

  it("assumes a text-only model unless the env says it reads images", async () => {
    const textOnly: Record<string, string> = { ...env, LLM_MODEL: "Qwen/Qwen3-32B" };
    delete textOnly.LLM_READS_IMAGES;
    const ctx = await createCtx(testSettings(textOnly), () => new Date());
    try {
      const [p] = await ctx.db.select().from(llmProviders);
      expect(p.settings_json).toMatchObject({ vision: false });
    } finally {
      await ctx.close();
    }
  });

  it("creates no model without one in the env", async () => {
    expect(await app.ctx.db.select().from(llmProviders).where(eq(llmProviders.kind, "vllm"))).toEqual([]);
  });
});
