import { and, eq, isNull, ne, count } from "drizzle-orm";
import { isAdmin } from "../auth/service";
import type { Ctx } from "../context";
import { users, type User } from "../db/schema";
import { HttpError } from "../errors";
import * as limits from "../limits";
import { iso } from "../users/json";

export const LAST_SUPER = "There must be at least one active super admin.";

export async function target(ctx: Ctx, uid: string): Promise<User> {
  const [u] = await ctx.db.select().from(users).where(eq(users.id, uid));
  if (!u || u.deleted_at) throw new HttpError(404, "That user wasn't found.");
  return u;
}

/** Only a super admin may change another admin. */
export function guard(actor: User, t: User): void {
  if (isAdmin(t) && actor.role !== "super_admin") throw new HttpError(403, "Only a super admin can change another admin.");
}

/** Call before removing super admin rights or active status from [t]. */
export async function keepsASuperAdmin(ctx: Ctx, t: User): Promise<void> {
  if (t.role !== "super_admin" || t.status !== "active") return;
  const [row] = await ctx.db
    .select({ n: count() })
    .from(users)
    .where(and(eq(users.role, "super_admin"), eq(users.status, "active"), ne(users.id, t.id), isNull(users.deleted_at)));
  if (!Number(row?.n)) throw new HttpError(422, LAST_SUPER);
}

export async function userRow(ctx: Ctx, u: User) {
  return {
    id: u.id,
    name: u.name,
    email: u.email,
    role: u.role,
    status: u.status,
    department: u.department,
    reason: u.reason,
    must_change_password: u.must_change_password,
    last_active_at: iso(u.last_active_at),
    last_login_at: iso(u.last_login_at),
    created_at: iso(u.created_at),
    ...(await limits.usageFor(ctx, u)),
  };
}

export const snapshot = (u: User) => ({ status: u.status, role: u.role, name: u.name, department: u.department });

/** Midnight (in the studio's time zone) at the start of a YYYY-MM-DD date, as a UTC instant. */
export function parseDate(v: string | undefined, tz: string): Date | null {
  if (!v) return null;
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(v);
  const probe = m ? new Date(Date.UTC(+m[1], +m[2] - 1, +m[3], 12)) : null;
  if (!probe || Number.isNaN(probe.getTime())) throw new HttpError(422, `Use a date like 2026-12-10, not '${v}'.`);
  return limits.starts(probe, tz).day;
}

export const DAY = 86_400_000;

/** YYYY-MM-DD of [d] in [tz]. */
export const localDate = (d: Date, tz: string) =>
  new Intl.DateTimeFormat("en-CA", { timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit" }).format(d);
