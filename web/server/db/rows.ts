/**
 * Insert or update one row and get it back. MySQL has no RETURNING, so the id is made
 * here (when not given) and the row is read back by its primary key.
 */
import { eq } from "drizzle-orm";
import type { MySqlColumn, MySqlTable } from "drizzle-orm/mysql-core";
import type { Db } from "./client";

type WithId = MySqlTable & { id: MySqlColumn };

export async function insertRow<T extends WithId>(db: Db, table: T, values: T["$inferInsert"]): Promise<T["$inferSelect"]> {
  const id = (values as { id?: string }).id ?? crypto.randomUUID();
  await db.insert(table).values({ ...values, id } as T["$inferInsert"]);
  return byId(db, table, id);
}

export async function updateRow<T extends WithId>(db: Db, table: T, id: string, set: Partial<T["$inferInsert"]>): Promise<T["$inferSelect"]> {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any -- drizzle's update().set() type is table-specific
  await db.update(table).set(set as any).where(eq(table.id, id));
  return byId(db, table, id);
}

async function byId<T extends WithId>(db: Db, table: T, id: string): Promise<T["$inferSelect"]> {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any -- select().from() needs the concrete table type
  const [row] = await db.select().from(table as any).where(eq(table.id, id));
  return row as T["$inferSelect"];
}
