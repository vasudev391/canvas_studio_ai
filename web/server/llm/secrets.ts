import { createCipheriv, createDecipheriv, createHash, randomBytes } from "node:crypto";

/** Encrypts model-server API keys at rest with AES-256-GCM. Stored as "v1:" + base64(iv | tag | ciphertext). */
const key = (secret: string) => createHash("sha256").update(secret).digest();

export function encrypt(value: string, secret: string): string {
  if (!value) return "";
  const iv = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", key(secret), iv);
  const body = Buffer.concat([cipher.update(value, "utf8"), cipher.final()]);
  return "v1:" + Buffer.concat([iv, cipher.getAuthTag(), body]).toString("base64");
}

/** The plain key, or "" when there is none or it can't be read (wrong secret, old format). */
export function decrypt(value: string, secret: string): string {
  if (!value?.startsWith("v1:")) return "";
  try {
    const raw = Buffer.from(value.slice(3), "base64");
    const decipher = createDecipheriv("aes-256-gcm", key(secret), raw.subarray(0, 12));
    decipher.setAuthTag(raw.subarray(12, 28));
    return Buffer.concat([decipher.update(raw.subarray(28)), decipher.final()]).toString("utf8");
  } catch {
    return "";
  }
}

export const keySecret = (s: { KEY_ENCRYPTION_KEY: string; JWT_SECRET: string }) => s.KEY_ENCRYPTION_KEY || s.JWT_SECRET;
