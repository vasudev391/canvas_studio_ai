import type { NextConfig } from "next";

// During the move, any /api route not yet ported to app/api can fall through to the
// old FastAPI server. Leave LEGACY_API_ORIGIN unset once everything is ported.
const legacyApi = process.env.LEGACY_API_ORIGIN;

const nextConfig: NextConfig = {
  output: "standalone",
  cacheComponents: true,
  partialPrefetching: true,
  // Native and WASM packages and the database drivers; keep them out of the bundle.
  serverExternalPackages: ["@node-rs/argon2", "@electric-sql/pglite", "pg", "mysql2"],
  // Migrations are read from disk at start-up; ship them with the standalone server.
  outputFileTracingIncludes: { "/api/**": ["./server/db/migrations/**/*"] },
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
  async rewrites() {
    return legacyApi ? { beforeFiles: [], afterFiles: [], fallback: [{ source: "/api/:path*", destination: `${legacyApi}/api/:path*` }] } : [];
  },
};

export default nextConfig;
