import { createHash, randomBytes, randomInt } from "node:crypto";
import { hash, verify } from "@node-rs/argon2";

// Same parameters as Python's argon2-cffi defaults (argon2id, 64 MiB, t=3, p=4),
// so hashes made by the FastAPI backend keep working.
const OPTIONS = { algorithm: 2 /* Argon2id */, memoryCost: 65536, timeCost: 3, parallelism: 4 } as const;

export const PASSWORD_RULE = "Use at least 10 characters with a letter, a number and a symbol.";

export function hashPassword(password: string): Promise<string> {
  return hash(password, OPTIONS);
}

export async function verifyPassword(password: string, passwordHash: string): Promise<boolean> {
  try {
    return await verify(passwordHash, password);
  } catch {
    return false; // not an argon2 hash
  }
}

/** A message a person can read, or null when the password is fine. */
export function checkPasswordRule(password: string): string | null {
  if (password.length < 10 || !/[A-Za-z]/.test(password) || !/\d/.test(password) || !/[^A-Za-z0-9]/.test(password)) {
    return PASSWORD_RULE;
  }
  return null;
}

export const normalizeEmail = (email: string) => email.trim().toLowerCase();

export const newToken = () => randomBytes(32).toString("base64url");

export const sha256 = (value: string) => createHash("sha256").update(value).digest("hex");

/** Meets the password rule; the user must change it on next sign-in. */
export const tempPassword = () => `Nj-${randomBytes(9).toString("base64url").slice(0, 12)}-${randomInt(10, 100)}`;
