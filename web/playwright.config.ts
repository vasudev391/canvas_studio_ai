import { defineConfig } from "@playwright/test";

const port = Number(process.env.PORT ?? 3100);

// Runs against the production build (standalone server), the way it ships.
export default defineConfig({
  testDir: "e2e",
  use: { baseURL: `http://localhost:${port}`, trace: "off" },
  webServer: {
    command: `npm run start`,
    env: { PORT: String(port) },
    url: `http://localhost:${port}`,
    reuseExistingServer: !process.env.CI,
  },
});
