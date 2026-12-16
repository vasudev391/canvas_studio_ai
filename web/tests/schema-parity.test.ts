/** The PostgreSQL and MySQL schemas must define the same tables and columns. */
import { getTableColumns, getTableName, type Table } from "drizzle-orm";
import { describe, expect, it } from "vitest";
import * as my from "@/server/db/schema/mysql";
import * as pg from "@/server/db/schema/pg";

const shape = (mod: Record<string, unknown>) =>
  Object.fromEntries(
    Object.entries(mod)
      .filter(([, v]) => v && typeof v === "object" && Symbol.for("drizzle:IsDrizzleTable") in (v as object))
      .map(([k, t]) => [
        k,
        {
          name: getTableName(t as Table),
          columns: Object.fromEntries(
            Object.entries(getTableColumns(t as Table)).map(([c, col]) => [c, { name: col.name, notNull: col.notNull, primary: col.primary }]),
          ),
        },
      ]),
  );

describe("schemas", () => {
  it("match between PostgreSQL and MySQL", () => {
    const a = shape(pg);
    expect(Object.keys(a).length).toBeGreaterThan(20);
    expect(shape(my)).toEqual(a);
  });
});
