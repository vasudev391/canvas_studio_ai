import { and, eq, inArray, isNull } from "drizzle-orm";
import * as appSettings from "../app-settings";
import * as audit from "../audit";
import type { Caller, Ctx } from "../context";
import { emailOutbox, loginEvents, refreshTokens, users, type User } from "../db/schema";
import { HttpError } from "../errors";
import { userJson } from "../users/json";
import { checkPasswordRule, hashPassword, newToken, normalizeEmail, sha256, verifyPassword } from "./passwords";
import { accessToken, decodeAccess } from "./tokens";
import { insertRow, updateRow } from "../db/rows";

export const ADMIN_ROLES = ["admin", "super_admin"] as const;
export const isAdmin = (u: Pick<User, "role">) => (ADMIN_ROLES as readonly string[]).includes(u.role);
const LOCK_AFTER = 5;
const LOCK_MINUTES = 15;

const WRONG = "Wrong email or password.";
const LOCKED = "Account locked. Try again in 15 minutes.";
const NOT_ADMIN = "This account isn't an admin.";
const EXPIRED = "Your session has expired. Please sign in again.";
const STATUS_MESSAGES: Record<string, string> = {
  pending: "Your account is waiting for admin approval.",
  disabled: "This account is disabled. Ask an admin.",
  rejected: "Your request for access was not approved.",
};

export interface Tokens {
  access: string;
  refresh: string;
  user: ReturnType<typeof userJson>;
}

export function statusError(user: User): HttpError | null {
  if (user.deleted_at) return new HttpError(403, STATUS_MESSAGES.disabled);
  const msg = STATUS_MESSAGES[user.status];
  return msg ? new HttpError(403, msg) : null;
}

export async function issueRefresh(ctx: Ctx, user: User, caller: Caller = { ip: "", userAgent: "" }): Promise<string> {
  const raw = newToken();
  await ctx.db.insert(refreshTokens).values({
    user_id: user.id,
    token_hash: sha256(raw),
    expires_at: new Date(ctx.now().getTime() + ctx.settings.REFRESH_DAYS * 86_400_000),
    ip: caller.ip.slice(0, 64),
    user_agent: caller.userAgent.slice(0, 255),
    created_at: ctx.now(),
  });
  return raw;
}

export async function revokeAll(ctx: Ctx, userId: string): Promise<void> {
  await ctx.db
    .update(refreshTokens)
    .set({ revoked_at: ctx.now() })
    .where(and(eq(refreshTokens.user_id, userId), isNull(refreshTokens.revoked_at)));
}

async function tokens(ctx: Ctx, user: User, refresh: string): Promise<Tokens> {
  return { access: await accessToken(user, ctx.settings, ctx.now()), refresh, user: userJson(user) };
}

async function userById(ctx: Ctx, id: string): Promise<User | undefined> {
  const [u] = await ctx.db.select().from(users).where(eq(users.id, id));
  return u;
}

export async function userByEmail(ctx: Ctx, email: string): Promise<User | undefined> {
  const [u] = await ctx.db.select().from(users).where(eq(users.email, normalizeEmail(email)));
  return u;
}

export async function login(
  ctx: Ctx,
  input: { email: string; password: string; as_admin?: boolean },
  caller: Caller = { ip: "", userAgent: "" },
): Promise<Tokens> {
  const email = normalizeEmail(input.email);
  const user = await userByEmail(ctx, email);
  const now = ctx.now();
  const event = (success: boolean, reason: string, userId: string | null) =>
    ctx.db.insert(loginEvents).values({
      user_id: userId,
      email_tried: email.slice(0, 254),
      success,
      reason,
      ip: caller.ip.slice(0, 64),
      user_agent: caller.userAgent.slice(0, 255),
      created_at: now,
    });
  const fail = async (reason: string, err: HttpError): Promise<never> => {
    await event(false, reason, user?.id ?? null);
    throw err;
  };

  if (!user) return fail("unknown email", new HttpError(401, WRONG));
  if (user.locked_until && user.locked_until > now) return fail("locked", new HttpError(403, LOCKED));
  if (!(await verifyPassword(input.password, user.password_hash))) {
    let failed = user.failed_logins + 1;
    let lockedUntil = user.locked_until;
    if (failed >= LOCK_AFTER) {
      failed = 0;
      lockedUntil = new Date(now.getTime() + LOCK_MINUTES * 60_000);
    }
    await ctx.db.update(users).set({ failed_logins: failed, locked_until: lockedUntil }).where(eq(users.id, user.id));
    return fail("wrong password", new HttpError(401, WRONG));
  }
  await ctx.db.update(users).set({ failed_logins: 0, locked_until: null }).where(eq(users.id, user.id));
  const err = statusError(user);
  if (err) return fail(`status ${user.status}`, err);
  if (input.as_admin && !isAdmin(user)) return fail("not admin", new HttpError(403, NOT_ADMIN));

  const fresh = await updateRow(ctx.db, users, user.id, { last_login_at: now, last_active_at: now, failed_logins: 0, locked_until: null });
  const refresh = await issueRefresh(ctx, fresh, caller);
  await event(true, input.as_admin ? "admin" : "user", user.id);
  return tokens(ctx, fresh, refresh);
}

export async function refresh(ctx: Ctx, raw: string): Promise<Tokens> {
  const [row] = await ctx.db.select().from(refreshTokens).where(eq(refreshTokens.token_hash, sha256(raw)));
  if (!row || row.revoked_at || row.expires_at <= ctx.now()) throw new HttpError(401, EXPIRED);
  const user = await userById(ctx, row.user_id);
  if (!user || statusError(user)) throw new HttpError(401, EXPIRED);
  await ctx.db.update(refreshTokens).set({ revoked_at: ctx.now() }).where(eq(refreshTokens.id, row.id)); // rotate
  const next = await issueRefresh(ctx, user, { ip: row.ip, userAgent: row.user_agent });
  return tokens(ctx, user, next);
}

export async function logout(ctx: Ctx, raw: string): Promise<void> {
  await ctx.db
    .update(refreshTokens)
    .set({ revoked_at: ctx.now() })
    .where(and(eq(refreshTokens.token_hash, sha256(raw)), isNull(refreshTokens.revoked_at)));
}

/** The signed-in user for an access token, or 401 / 403. Marks them active at most once a minute. */
export async function currentUser(ctx: Ctx, token: string): Promise<User> {
  const user = await userById(ctx, await decodeAccess(token, ctx.settings, ctx.now()));
  if (!user) throw new HttpError(401, "Please sign in.");
  const err = statusError(user);
  if (err) throw err;
  const now = ctx.now();
  if (!user.last_active_at || now.getTime() - user.last_active_at.getTime() > 60_000) {
    await ctx.db.update(users).set({ last_active_at: now }).where(eq(users.id, user.id));
    user.last_active_at = now;
  }
  return user;
}

export async function changePassword(
  ctx: Ctx,
  user: User,
  input: { current: string; new: string },
  caller: Caller = { ip: "", userAgent: "" },
): Promise<Tokens> {
  // 422, not 401: a client reads 401 as "your session expired".
  if (!(await verifyPassword(input.current, user.password_hash))) throw new HttpError(422, "Your current password is wrong.");
  const msg = checkPasswordRule(input.new);
  if (msg) throw new HttpError(422, msg);
  const fresh = await updateRow(ctx.db, users, user.id, { password_hash: await hashPassword(input.new), must_change_password: false });
  await revokeAll(ctx, user.id); // signs out every other session
  return tokens(ctx, fresh, await issueRefresh(ctx, fresh, caller));
}

/** What the sign-up page needs before it shows the form: whether it's open, and which email domains it takes. */
export async function signupInfo(ctx: Ctx): Promise<{ open: boolean; allowed_domains: string[] }> {
  return {
    open: Boolean(await appSettings.get<boolean>(ctx, "signup_open")),
    allowed_domains: (await appSettings.get<string[]>(ctx, "allowed_domains")) ?? [],
  };
}

export async function signup(
  ctx: Ctx,
  input: { name: string; email: string; password: string; department?: string; reason?: string },
  caller: Caller = { ip: "", userAgent: "" },
): Promise<{ detail: string }> {
  if (!(await appSettings.get<boolean>(ctx, "signup_open"))) {
    throw new HttpError(403, "Sign-up is closed. Ask an admin for an account.");
  }
  const email = normalizeEmail(input.email);
  const domain = email.split("@").pop() ?? "";
  if (!email.includes("@") || !domain.includes(".")) throw new HttpError(422, "Enter a valid email address.");
  const domains = (await appSettings.get<string[]>(ctx, "allowed_domains")) ?? [];
  if (domains.length && !domains.includes(domain)) throw new HttpError(422, `Use your work email (${domains.join(", ")}).`);
  const msg = checkPasswordRule(input.password);
  if (msg) throw new HttpError(422, msg);
  if (await userByEmail(ctx, email)) throw new HttpError(409, "An account with this email already exists.");
  const user = await insertRow(ctx.db, users, {
      email,
      name: input.name.trim(),
      password_hash: await hashPassword(input.password),
      status: "pending",
      role: "user",
      department: (input.department ?? "").trim(),
      reason: (input.reason ?? "").trim(),
      created_at: ctx.now(),
    });
  const admins = await ctx.db
    .select()
    .from(users)
    .where(and(inArray(users.role, [...ADMIN_ROLES]), eq(users.status, "active")));
  for (const admin of admins) {
    await ctx.db.insert(emailOutbox).values({
      to_email: admin.email,
      template: "signup_pending",
      payload_json: { name: user.name, email, reason: user.reason },
      created_at: ctx.now(),
    });
  }
  await audit.log(ctx, null, "user.signup", "user", user.id, { after: { email }, ip: caller.ip });
  return { detail: "Thanks. An admin will review your request and email you." };
}
