import { jwtVerify, SignJWT } from "jose";
import type { Settings } from "../config";
import type { User } from "../db/schema";
import { HttpError } from "../errors";

const key = (settings: Settings) => new TextEncoder().encode(settings.JWT_SECRET);

/** Short-lived access token (HS256), the same claims the FastAPI backend issued. */
export function accessToken(user: Pick<User, "id" | "role">, settings: Settings, now: Date): Promise<string> {
  const iat = Math.floor(now.getTime() / 1000);
  return new SignJWT({ role: user.role, type: "access" })
    .setProtectedHeader({ alg: "HS256", typ: "JWT" })
    .setSubject(user.id)
    .setIssuedAt(iat)
    .setExpirationTime(iat + settings.ACCESS_MINUTES * 60)
    .sign(key(settings));
}

/** The user id in a valid access token, or 401. */
export async function decodeAccess(token: string, settings: Settings, now: Date): Promise<string> {
  let payload;
  try {
    ({ payload } = await jwtVerify(token, key(settings), { algorithms: ["HS256"], currentDate: now }));
  } catch {
    throw new HttpError(401, "Your session has expired. Please sign in again.");
  }
  if (payload.type !== "access" || typeof payload.sub !== "string") throw new HttpError(401, "Please sign in.");
  return payload.sub;
}
