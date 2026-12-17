import { readdirSync, readFileSync, statSync } from "node:fs";
import { createServer, type Server } from "node:http";
import path from "node:path";
import { expect, test, type APIRequestContext } from "@playwright/test";
import JSZip from "jszip";

// Test-only accounts, set for the test server in playwright.config.ts.
const USER = { email: "catdeo@gmail.com", password: "E2e-only-pass-123!" };
const ADMIN = { email: "johndeo@gmail.com", password: "E2e-only-admin-123!" };
const MODEL_PORT = 3199;

const ANALYSIS = {
  summary: "A policy report for the Insurance Desk.",
  from_images: "",
  screens: [{ name: "Policy list", purpose: "See policies" }, { name: "Policy detail", purpose: "One policy" }],
  approach: "Cards on the background, chips to filter.",
  questions: [],
};
const SCREEN_PLAN = {
  screens: [
    { name: "Policy list", purpose: "See policies", widgets: ["NjAppBar", "NjChip", "NjCard", "NjPrimaryButton"], patterns: ["insurance-desk-policy-report"], new_widgets: [] },
    { name: "Policy detail", purpose: "One policy", widgets: ["NjAppBar", "NjCard"], patterns: [], new_widgets: [] },
  ],
  new_widgets: [],
};
const page = (body: string) =>
  `Built.\n\`\`\`html\n<!DOCTYPE html><html><head><meta charset="utf-8"><style>body{margin:0;background:#F4F6FA;font-family:Inter,sans-serif;color:#1A1A1A;font-size:14px}</style></head><body>${body}</body></html>\n\`\`\``;
const GOOD = page(
  `<header data-nj-widget="NjAppBar" style="background:#083A7A;color:#FFFFFF;padding:12px 16px;font-size:16px;font-weight:600">Policies</header><section data-nj-widget="NjCard" style="background:#FFFFFF;border-radius:12px;padding:16px;margin:16px">Policy NJ-1002</section>`,
);
const BAD = page(`<h1 style="color:#FF0000">Policy detail</h1>`);

/** An OpenAI-style model server that answers like Qwen would, by the step it is asked for. */
function fakeModel(): Promise<Server> {
  const server = createServer((req, res) => {
    let body = "";
    req.on("data", (c) => (body += c));
    req.on("end", () => {
      res.setHeader("Content-Type", "application/json");
      if (req.url?.endsWith("/models")) return res.end(JSON.stringify({ data: [{ id: "qwen3", max_model_len: 32768 }] }));
      const msgs = (JSON.parse(body || "{}").messages ?? []) as { content: string }[];
      const sys = String(msgs[0]?.content ?? "");
      let answer = "{}";
      if (sys.includes("planning screens with a fixed design kit")) answer = JSON.stringify(SCREEN_PLAN);
      else if (sys.includes("Do not design yet")) answer = JSON.stringify(ANALYSIS);
      else if (sys.includes("using ONLY the design kit")) {
        const all = msgs.map((m) => String(m.content)).join("\n");
        // Policy detail fails its build and both repairs; asking for a change then fixes it.
        answer = all.includes("Build only the screen: Policy detail") && !all.includes("Use the kit colours") ? BAD : GOOD;
      }
      res.end(JSON.stringify({ choices: [{ message: { content: answer }, finish_reason: "stop" }], usage: { prompt_tokens: 10, completion_tokens: 20 } }));
    });
  });
  return new Promise((resolve) => server.listen(MODEL_PORT, () => resolve(server)));
}

async function signIn(request: APIRequestContext, who: { email: string; password: string }) {
  const r = await request.post("/api/auth/login", { data: { ...who, set_cookie: true } });
  expect(r.ok(), await r.text()).toBeTruthy();
}

const csrf = { "X-NJ-CSRF": "1" };
const kitDir = path.join(__dirname, "..", "samples", "kits", "nj-demo", "core");
const walk = (dir: string): string[] => readdirSync(dir).flatMap((n) => (statSync(path.join(dir, n)).isDirectory() ? walk(path.join(dir, n)) : [path.join(dir, n)]));

let model: Server;
test.beforeAll(async ({ playwright, baseURL }) => {
  model = await fakeModel();
  const admin = await playwright.request.newContext({ baseURL });
  await signIn(admin, ADMIN);
  const p = await admin.post("/api/llm/providers", { headers: csrf, data: { name: "Fake Qwen", kind: "vllm", base_url: `http://localhost:${MODEL_PORT}/v1`, model: "qwen3" } });
  expect(p.ok(), await p.text()).toBeTruthy();
  const a = await admin.post("/api/llm/active", { headers: csrf, data: { id: (await p.json()).id } });
  expect(a.ok(), await a.text()).toBeTruthy();
  await admin.dispose();
});
test.afterAll(() => new Promise<void>((r) => model.close(() => r())));

test("a kit chat goes from requirement to approved screens, and a failing screen can't be approved", async ({ page }) => {
  test.setTimeout(120_000);
  await page.goto("/login");
  await page.getByLabel("Work email").fill(USER.email);
  await page.getByLabel("Password", { exact: true }).fill(USER.password);
  await page.keyboard.press("Enter");
  await page.waitForURL((u) => !u.pathname.startsWith("/login"));

  // Import the sample kit through the Design kits page and use it.
  const zip = new JSZip();
  for (const f of walk(kitDir)) zip.file(path.relative(kitDir, f).split(path.sep).join("/"), readFileSync(f));
  await page.goto("/kits");
  await page.getByLabel("Kit zip file").setInputFiles({ name: "nj-demo-core.zip", mimeType: "application/zip", buffer: await zip.generateAsync({ type: "nodebuffer" }) });
  await expect(page.getByText("Imported nj-demo-core.zip")).toBeVisible();
  await page.getByRole("button", { name: "Use NJ Demo Core for new chats" }).click();

  // Requirement → analysis.
  await page.goto("/");
  await page.getByRole("textbox", { name: "Describe the screen" }).fill("Insurance Desk policy report for partners");
  await page.getByRole("button", { name: "Generate UI" }).click();
  await page.waitForURL(/\/chat\//);
  await expect(page.getByText("Kit · NJ Demo Core · v1")).toBeVisible();
  await page.getByRole("button", { name: "Approve and plan screens" }).click();

  // Screen plan → build.
  await expect(page.getByRole("heading", { name: "Screen plan · waiting for your approval" })).toBeVisible();
  await page.getByRole("button", { name: "Approve screen plan" }).click();
  await expect(page.getByRole("heading", { name: "Screen plan approved" })).toBeVisible();
  await page.getByRole("tab", { name: "Screens" }).click();
  await page.getByRole("button", { name: "Build Policy list" }).click();
  await expect(page.getByText("Every value is from the kit")).toBeVisible({ timeout: 30_000 });
  await page.getByRole("button", { name: "Approve this screen" }).click();
  await expect(page.getByText("Approved", { exact: true }).first()).toBeVisible();

  // A screen that still fails after its repairs can't be approved.
  await page.getByRole("button", { name: "Build Policy detail" }).click();
  await expect(page.getByText("1 failure")).toBeVisible({ timeout: 30_000 });
  await expect(page.getByRole("button", { name: "Approve this screen" })).toBeDisabled();
  await expect(page.getByText("#FF0000 is not a kit colour", { exact: false })).toBeVisible();

  // A change fixes it; approving it finishes the chat.
  await page.getByRole("tab", { name: "Chat" }).click();
  await page.getByLabel("Ask for a change to Policy detail").fill("Use the kit colours for the title");
  await page.getByRole("button", { name: "Change screen" }).click();
  await page.getByRole("tab", { name: "Screens" }).click();
  await expect(page.getByText("Every value is from the kit")).toBeVisible({ timeout: 30_000 });
  await page.getByRole("button", { name: "Approve this screen" }).click();
  await expect(page.getByText("All screens approved")).toBeVisible();
});
