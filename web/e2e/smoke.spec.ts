import { expect, test } from "@playwright/test";

test("home renders and reports the backend state", async ({ page }) => {
  await page.goto("/");
  await expect(page.getByRole("heading", { level: 1, name: "NJ Canvas AI Studio" })).toBeVisible();
  // Without FastAPI running the status says so instead of failing silently.
  await expect(page.getByRole("status")).toContainText(/Backend (reachable|not reachable)/);
});

for (const [scheme, bg1] of [
  ["dark", "rgb(20, 23, 27)"],
  ["light", "rgb(242, 240, 234)"],
] as const) {
  test(`studio tokens follow the ${scheme} system theme`, async ({ page }) => {
    await page.emulateMedia({ colorScheme: scheme });
    await page.goto("/");
    expect(await page.evaluate(() => getComputedStyle(document.body).backgroundColor)).toBe(bg1);
  });
}
