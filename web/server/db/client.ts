import path from "node:path";
import { drizzle, type MySql2Database } from "drizzle-orm/mysql2";
import { migrate } from "drizzle-orm/mysql2/migrator";
import mysql from "mysql2/promise";
import * as schema from "./schema";

export type Db = MySql2Database<typeof schema>;

const migrationsFolder = path.join(process.cwd(), "server", "db", "migrations");

export interface Database {
  db: Db;
  close(): Promise<void>;
}

/**
 * Opens a MySQL 8 database (mysql://user:password@host:3306/name) and brings its tables
 * up to date. Times are read and written as UTC.
 */
export async function openDatabase(url: string): Promise<Database> {
  if (!/^mysql:\/\//.test(url)) throw new Error("DATABASE_URL must be a MySQL URL: mysql://user:password@host:3306/database");
  // A fresh object each time: mysql2 writes the parsed URL parts back into the options it is given.
  const options = (uri = url) => ({ uri, timezone: "Z", charset: "utf8mb4_0900_ai_ci" });
  // Migrations run on one connection (DDL), then the app uses a pool.
  const single = await connectCreating(url, options);
  try {
    await migrate(drizzle({ client: single, schema, mode: "default" }), { migrationsFolder });
  } finally {
    await single.end();
  }
  const pool = mysql.createPool({ ...options(), connectionLimit: 10 });
  return { db: drizzle({ client: pool, schema, mode: "default" }), close: () => pool.end() };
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
