import { expect, test } from "@playwright/test";

const USER = { email: "catdeo@gmail.com", password: "E2e-only-pass-123!" }; // set for the test server in playwright.config.ts

test("a signed-out visitor is sent to sign-in, and comes back after", async ({ page }) => {
  await page.goto("/history");
  await expect(page).toHaveURL(/\/login\?next=%2Fhistory$/);
  await page.getByLabel("Work email").fill(USER.email);
  await page.getByLabel("Password", { exact: true }).fill("wrong-password");
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page.locator("#login-error")).toHaveText("Wrong email or password.");
  await page.getByLabel("Password", { exact: true }).fill(USER.password);
  await page.keyboard.press("Enter");
  await expect(page).toHaveURL(/\/(history|settings\/password)$/);
});

test("signed in, home asks what screen you need", async ({ page }) => {
  await page.goto("/login");
  await page.getByLabel("Work email").fill(USER.email);
  await page.getByLabel("Password", { exact: true }).fill(USER.password);
  await page.keyboard.press("Enter");
  await page.waitForURL((u) => !u.pathname.startsWith("/login"));
  await page.goto("/");
  await expect(page.getByRole("heading", { level: 1, name: "What screen do you need?" })).toBeVisible();
  // Generate UI waits for a request.
  await expect(page.getByRole("button", { name: "Generate UI" })).toBeDisabled();
  await page.getByRole("button", { name: /SIP calculator/ }).click();
  await expect(page.getByRole("textbox", { name: "Describe the screen" })).toHaveValue(/SIP calculator/);
});

for (const [scheme, bg1] of [
  ["dark", "rgb(20, 23, 27)"],
  ["light", "rgb(242, 240, 234)"],
] as const) {
  test(`studio tokens follow the ${scheme} system theme`, async ({ page }) => {
    await page.emulateMedia({ colorScheme: scheme });
    await page.goto("/login");
    expect(await page.locator("main").evaluate((m) => getComputedStyle(m).backgroundColor)).toBe(bg1);
  });
}
