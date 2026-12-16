import { defineConfig } from "@playwright/test";

const port = Number(process.env.PORT ?? 3100);

// Runs against the production build (standalone server), the way it ships.
export default defineConfig({
  testDir: "e2e",
  use: { baseURL: `http://localhost:${port}`, trace: "off" },
  webServer: {
    command: `npm run start`,
    // A local throwaway database and a test-only secret: nothing here is a real credential.
    env: { PORT: String(port), DATABASE_URL: process.env.E2E_DATABASE_URL ?? "mysql://nj:nj-local-dev@127.0.0.1:3306/nj_e2e?allowPublicKeyRetrieval=true", JWT_SECRET: "e2e-only-secret-e2e-only-secret-1234", JOBS_INTERVAL_MINUTES: "0" },
    url: `http://localhost:${port}`,
    reuseExistingServer: !process.env.CI,
  },
});
