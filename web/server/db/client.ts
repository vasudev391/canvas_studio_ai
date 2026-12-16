import path from "node:path";
import { PGlite } from "@electric-sql/pglite";
import type { PgDatabase, PgQueryResultHKT } from "drizzle-orm/pg-core";
import { drizzle as drizzlePglite } from "drizzle-orm/pglite";
import { migrate as migratePglite } from "drizzle-orm/pglite/migrator";
import { drizzle as drizzlePg } from "drizzle-orm/node-postgres";
import { migrate as migratePg } from "drizzle-orm/node-postgres/migrator";
import { Pool } from "pg";
import * as schema from "./schema";

export type Db = PgDatabase<PgQueryResultHKT, typeof schema>;

const migrationsFolder = path.join(process.cwd(), "server", "db", "migrations");

export interface Database {
  db: Db;
  close(): Promise<void>;
}

/**
 * Opens the database and brings its tables up to date.
 * "" → PGlite in memory (tests, quick demos); "pglite:<dir>" → PGlite on disk (local dev);
 * anything else → a PostgreSQL server (production).
 */
export async function openDatabase(url: string): Promise<Database> {
  if (!url || url.startsWith("pglite:")) {
    const dir = url.slice("pglite:".length);
    const client = dir ? new PGlite(dir) : new PGlite();
    const db = drizzlePglite(client, { schema });
    await migratePglite(db, { migrationsFolder });
    return { db: db as unknown as Db, close: () => client.close() };
  }
  const pool = new Pool({ connectionString: url });
  const db = drizzlePg(pool, { schema });
  await migratePg(db, { migrationsFolder });
  return { db: db as unknown as Db, close: () => pool.end() };
}
