import { z } from "zod";

const bool = z
  .union([z.boolean(), z.string()])
  .transform((v) => (typeof v === "boolean" ? v : !["false", "0", "no", "off", ""].includes(v.toLowerCase())));

/**
 * Every setting comes from the environment (web/.env.local in development, never committed).
 * Same names as the FastAPI backend's .env, so one file works for both during the move.
 */
export const settingsSchema = z.object({
  // Not set → embedded PostgreSQL in memory. pglite:<dir> → embedded PostgreSQL on disk.
  // postgres://… → a PostgreSQL server. mysql://user:password@host:3306/db → a MySQL 8 server.
  DATABASE_URL: z.string().default(""),
  JWT_SECRET: z.string().min(32, "Set JWT_SECRET (at least 32 characters) in web/.env.local."),
  KEY_ENCRYPTION_KEY: z.string().default(""), // for model-server API keys; derived from JWT_SECRET if empty
  ACCESS_MINUTES: z.coerce.number().int().positive().default(15),
  REFRESH_DAYS: z.coerce.number().int().positive().default(7),

  DEFAULT_ADMIN_EMAIL: z.string().default("johndeo@gmail.com"),
  DEFAULT_ADMIN_PASSWORD: z.string().default(""),
  DEFAULT_USER_EMAIL: z.string().default("catdeo@gmail.com"),
  DEFAULT_USER_PASSWORD: z.string().default(""),

  LLM_DISPLAY_NAME: z.string().default("Qwen on NJ server"),
  LLM_PROVIDER: z.string().default("vllm"),
  LLM_API_URL: z.string().default(""),
  LLM_MODEL: z.string().default(""),
  LLM_API_KEY: z.string().default(""),
  // Off by default: most Qwen models (e.g. Qwen3-32B) are text-only and reject screenshots.
  LLM_READS_IMAGES: bool.default(false),

  SMTP_HOST: z.string().default(""),
  SMTP_PORT: z.coerce.number().int().default(587),
  SMTP_USER: z.string().default(""),
  SMTP_PASSWORD: z.string().default(""),
  SMTP_FROM: z.string().default(""),
  APP_URL: z.string().default("http://localhost:3000"),

  TIMEZONE: z.string().default("Asia/Kolkata"),
  STORAGE_DIR: z.string().default("storage"),
  // Secure session cookies need HTTPS; turn off only for local http.
  COOKIE_SECURE: bool.default(true),
  // How often the server sends queued email and removes old prompts and uploads. 0 turns it off.
  JOBS_INTERVAL_MINUTES: z.coerce.number().min(0).default(5),
});

export type Settings = z.infer<typeof settingsSchema>;

export function loadSettings(env: Record<string, string | undefined> = process.env): Settings {
  const parsed = settingsSchema.safeParse(env);
  if (!parsed.success) {
    throw new Error(parsed.error.issues.map((i) => `${i.path.join(".")}: ${i.message}`).join("; "));
  }
  return parsed.data;
}
