import { fileURLToPath } from "node:url";
import { defineConfig } from "vitest/config";

export default defineConfig({
  resolve: {
    alias: {
      "@": fileURLToPath(new URL(".", import.meta.url)),
      // Next.js guards server modules with this package; outside Next it would throw.
      "server-only": fileURLToPath(new URL("./tests/server-only-stub.ts", import.meta.url)),
    },
  },
  test: {
    include: ["tests/**/*.test.ts?(x)"],
    environment: "node",
    testTimeout: 20_000,
    hookTimeout: 30_000,
    // The server picks its database type from DATABASE_URL when it loads (tests/helpers.ts sets the real URL).
    env: { DATABASE_URL: process.env.TEST_DB === "mysql" ? "mysql://set-by-tests" : "" },
  },
});
