import { defineConfig } from "@playwright/test";

const port = Number(process.env.PORT ?? 3100);

// Runs against the production build (standalone server), the way it ships.
export default defineConfig({
  testDir: "e2e",
  use: { baseURL: `http://localhost:${port}`, trace: "off" },
  webServer: {
    command: `npm run start`,
    // An in-memory database and a test-only secret: nothing here is a real credential.
    env: { PORT: String(port), DATABASE_URL: process.env.E2E_DATABASE_URL ?? "", JWT_SECRET: "e2e-only-secret-e2e-only-secret-1234", JOBS_INTERVAL_MINUTES: "0", DEFAULT_USER_PASSWORD: "E2e-only-pass-123!", DEFAULT_ADMIN_PASSWORD: "E2e-only-admin-123!" },
    url: `http://localhost:${port}`,
    reuseExistingServer: !process.env.CI,
  },
});
