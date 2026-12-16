import { z } from "zod";

/** Request bodies for the auth API. Shared with the web app's forms. */
export const LoginIn = z.object({
  email: z.string().max(254),
  password: z.string().max(256),
  as_admin: z.boolean().default(false),
  // The web app asks for httpOnly session cookies; other clients use the returned tokens.
  set_cookie: z.boolean().default(false),
});

export const RefreshIn = z.object({ refresh: z.string().default("") }); // empty: read the refresh cookie

export const ChangePasswordIn = z.object({ current: z.string().max(256), new: z.string().max(256) });

export const SignupIn = z.object({
  name: z.string().min(1).max(120),
  email: z.string().max(254),
  password: z.string().max(256),
  department: z.string().max(120).default(""),
  reason: z.string().max(1000).default(""),
});
