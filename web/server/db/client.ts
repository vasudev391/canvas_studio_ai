import path from "node:path";
import { PGlite } from "@electric-sql/pglite";
import { drizzle as drizzleMysql, type MySql2Database } from "drizzle-orm/mysql2";
import { migrate as migrateMysql } from "drizzle-orm/mysql2/migrator";
import { drizzle as drizzlePg } from "drizzle-orm/node-postgres";
import { migrate as migratePg } from "drizzle-orm/node-postgres/migrator";
import { drizzle as drizzlePglite } from "drizzle-orm/pglite";
import { migrate as migratePglite } from "drizzle-orm/pglite/migrator";
import mysql from "mysql2/promise";
import { Pool } from "pg";
import * as mySchema from "./schema/mysql";
import * as pgSchema from "./schema/pg";
import { dialectOf, DIALECT } from "./schema";

/** Typed as the MySQL database; at run time it is the active one (see schema/index.ts). */
export type Db = MySql2Database<typeof mySchema>;

const migrations = (dialect: string) => path.join(process.cwd(), "server", "db", "migrations", dialect);

export interface Database {
  db: Db;
  close(): Promise<void>;
}

/**
 * Opens the database and brings its tables up to date:
 * - "" → embedded PostgreSQL (PGlite) in memory: tests, quick demos
 * - "pglite:<dir>" → embedded PostgreSQL on disk: local development, small installs
 * - "postgres://…" → a PostgreSQL server
 * - "mysql://…" → a MySQL 8 server
 */
export async function openDatabase(url: string): Promise<Database> {
  const dialect = dialectOf(url);
  if (dialect !== DIALECT) {
    throw new Error(`DATABASE_URL must be set in the environment before start-up (it chose ${DIALECT}, this one is ${dialect}).`);
  }
  if (dialect === "mysql") return openMysql(url);
  if (!url || url.startsWith("pglite:")) {
    const dir = url.slice("pglite:".length);
    const client = dir ? new PGlite(dir) : new PGlite();
    const db = drizzlePglite(client, { schema: pgSchema });
    await migratePglite(db, { migrationsFolder: migrations("pg") });
    return { db: db as unknown as Db, close: () => client.close() };
  }
  const pool = new Pool({ connectionString: url });
  const db = drizzlePg(pool, { schema: pgSchema });
  await migratePg(db, { migrationsFolder: migrations("pg") });
  return { db: db as unknown as Db, close: () => pool.end() };
}

async function openMysql(url: string): Promise<Database> {
  // A fresh object each time: mysql2 writes the parsed URL parts back into the options it is given.
  const options = (uri = url) => ({ uri, timezone: "Z", charset: "utf8mb4_0900_ai_ci" });
  // Migrations run on one connection (DDL), then the app uses a pool.
  const single = await connectCreating(url, options);
  try {
    await migrateMysql(drizzleMysql({ client: single, schema: mySchema, mode: "default" }), { migrationsFolder: migrations("mysql") });
  } finally {
    await single.end();
  }
  const pool = mysql.createPool({ ...options(), connectionLimit: 10 });
  return { db: drizzleMysql({ client: pool, schema: mySchema, mode: "default" }), close: () => pool.end() };
}

/** Connects, creating the database first if the server doesn't have it yet. */
async function connectCreating(url: string, options: (uri?: string) => mysql.ConnectionOptions) {
  try {
    return await mysql.createConnection(options());
  } catch (err) {
    if ((err as { code?: string }).code !== "ER_BAD_DB_ERROR") throw err;
    const u = new URL(url);
    const name = decodeURIComponent(u.pathname.slice(1));
    u.pathname = "/";
    const server = await mysql.createConnection(options(u.toString()));
    try {
      await server.query(`CREATE DATABASE IF NOT EXISTS \`${name.replaceAll("`", "``")}\``);
    } finally {
      await server.end();
    }
    return mysql.createConnection(options());
  }
}
