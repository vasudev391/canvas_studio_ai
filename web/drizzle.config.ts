import { defineConfig } from "drizzle-kit";

// `npm run db:generate` writes migrations for both databases (DB=pg or DB=mysql picks one).
const mysql = process.env.DB === "mysql";

export default defineConfig({
  dialect: mysql ? "mysql" : "postgresql",
  schema: mysql ? "./server/db/schema/mysql.ts" : "./server/db/schema/pg.ts",
  out: mysql ? "./server/db/migrations/mysql" : "./server/db/migrations/pg",
});
