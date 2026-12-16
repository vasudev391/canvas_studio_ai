/** The few query shapes that differ between PostgreSQL and MySQL. */
import { sql, type SQL } from "drizzle-orm";
import type { MySqlColumn, MySqlTable } from "drizzle-orm/mysql-core";
import type { Db } from "./client";
import { DIALECT } from "./schema";

/** Case-insensitive "contains" (MySQL's collation already ignores case; Postgres's LIKE doesn't). */
export const containsText = (column: MySqlColumn, text: string): SQL =>
  sql`lower(${column}) like ${`%${text.toLowerCase().replace(/[\\%_]/g, (c) => `\\${c}`)}%`}`;

/** Insert, or update [set] when a row with the same primary key exists. */
export async function upsert<T extends MySqlTable>(db: Db, table: T, key: MySqlColumn, values: T["$inferInsert"], set: Partial<T["$inferInsert"]>) {
  const insert = db.insert(table).values(values);
  if (DIALECT === "mysql") {
    await insert.onDuplicateKeyUpdate({ set });
  } else {
    // At run time this is a Postgres insert (see schema/index.ts).
    await (insert as unknown as { onConflictDoUpdate(c: { target: MySqlColumn; set: unknown }): Promise<unknown> }).onConflictDoUpdate({ target: key, set });
  }
}
