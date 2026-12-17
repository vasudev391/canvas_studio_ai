/**
 * Every table, ported one to one from backend/app/models (FastAPI). Column names stay
 * snake_case so the JSON the API returns keeps the shapes the Flutter app reads.
 *
 * PostgreSQL version (the default). mysql.ts holds the same tables for MySQL; a test
 * checks the two stay alike. Timestamps are stamped by the app, as in mysql.ts.
 */
import {
  boolean,
  doublePrecision,
  index,
  integer,
  jsonb,
  pgTable,
  text,
  timestamp,
  varchar,
  type AnyPgColumn,
  uniqueIndex,
} from "drizzle-orm/pg-core";
import { stamp } from "../clock";

const now = () => stamp();

const id = () =>
  varchar("id", { length: 36 })
    .primaryKey()
    .$defaultFn(() => crypto.randomUUID());
const ts = (name: string) => timestamp(name, { withTimezone: true, mode: "date" });
const createdAt = () => ts("created_at").notNull().defaultNow().$defaultFn(now);
const userRef = (name: string) => varchar(name, { length: 36 }).references((): AnyPgColumn => users.id);

export const users = pgTable("users", {
  id: id(),
  email: varchar("email", { length: 254 }).notNull().unique(),
  name: varchar("name", { length: 120 }).notNull(),
  password_hash: varchar("password_hash", { length: 255 }).notNull(),
  role: varchar("role", { length: 20 }).notNull().default("user"), // user | admin | super_admin
  status: varchar("status", { length: 20 }).notNull().default("pending"), // pending | active | disabled | rejected
  department: varchar("department", { length: 120 }).notNull().default(""),
  reason: text("reason").notNull().default(""),
  must_change_password: boolean("must_change_password").notNull().default(false),
  failed_logins: integer("failed_logins").notNull().default(0),
  locked_until: ts("locked_until"),
  approved_by: userRef("approved_by"),
  approved_at: ts("approved_at"),
  last_login_at: ts("last_login_at"),
  last_active_at: ts("last_active_at"),
  created_at: createdAt(),
  deleted_at: ts("deleted_at"),
}, (t) => [index("ix_users_status").on(t.status)]);

export const refreshTokens = pgTable("refresh_tokens", {
  id: id(),
  user_id: userRef("user_id").notNull(),
  token_hash: varchar("token_hash", { length: 64 }).notNull().unique(),
  expires_at: ts("expires_at").notNull(),
  revoked_at: ts("revoked_at"),
  user_agent: varchar("user_agent", { length: 255 }).notNull().default(""),
  ip: varchar("ip", { length: 64 }).notNull().default(""),
  created_at: createdAt(),
}, (t) => [index("ix_refresh_tokens_user_id").on(t.user_id)]);

export const loginEvents = pgTable("login_events", {
  id: id(),
  user_id: userRef("user_id"),
  email_tried: varchar("email_tried", { length: 254 }).notNull(),
  success: boolean("success").notNull(),
  reason: varchar("reason", { length: 120 }).notNull().default(""),
  ip: varchar("ip", { length: 64 }).notNull().default(""),
  user_agent: varchar("user_agent", { length: 255 }).notNull().default(""),
  created_at: createdAt(),
}, (t) => [index("ix_login_events_user_id").on(t.user_id)]);

export const usagePlans = pgTable("usage_plans", {
  id: id(),
  name: varchar("name", { length: 60 }).notNull(),
  monthly_generations: integer("monthly_generations").notNull(),
  daily_generations: integer("daily_generations").notNull(),
  max_upload_mb: integer("max_upload_mb").notNull(),
  is_default: boolean("is_default").notNull().default(false),
});

export const userLimits = pgTable("user_limits", {
  user_id: varchar("user_id", { length: 36 }).primaryKey().references(() => users.id),
  plan_id: varchar("plan_id", { length: 36 }).references(() => usagePlans.id),
  monthly_override: integer("monthly_override"),
  daily_override: integer("daily_override"),
  allowed_provider_ids: jsonb("allowed_provider_ids").$type<string[] | null>(),
  updated_by: userRef("updated_by"),
  updated_at: ts("updated_at").notNull().defaultNow().$defaultFn(now).$onUpdate(now),
  // Set by "reset today": usage before this moment does not count toward today's cap.
  day_reset_at: ts("day_reset_at"),
});

export const usageTopups = pgTable("usage_topups", {
  id: id(),
  user_id: userRef("user_id").notNull(),
  month: varchar("month", { length: 7 }).notNull(), // YYYY-MM (IST)
  extra_generations: integer("extra_generations").notNull(),
  reason: varchar("reason", { length: 255 }).notNull().default(""),
  granted_by: userRef("granted_by"),
  created_at: createdAt(),
}, (t) => [index("ix_usage_topups_user_id").on(t.user_id)]);

export const usageEvents = pgTable("usage_events", {
  id: id(),
  user_id: userRef("user_id").notNull(),
  chat_id: varchar("chat_id", { length: 36 }),
  provider_id: varchar("provider_id", { length: 36 }),
  model: varchar("model", { length: 120 }).notNull().default(""),
  kind: varchar("kind", { length: 20 }).notNull(), // generate | srs | test
  success: boolean("success").notNull(),
  error: text("error").notNull().default(""),
  prompt_tokens: integer("prompt_tokens").notNull().default(0),
  completion_tokens: integer("completion_tokens").notNull().default(0),
  seconds: doublePrecision("seconds").notNull().default(0),
  created_at: createdAt(),
}, (t) => [index("ix_usage_user_time").on(t.user_id, t.created_at)]);

export const projects = pgTable("projects", {
  id: id(),
  owner_id: userRef("owner_id").notNull(),
  name: varchar("name", { length: 200 }).notNull(),
  state_management: varchar("state_management", { length: 60 }).notNull().default(""),
  widget_count: integer("widget_count").notNull().default(0),
  created_at: createdAt(),
  deleted_at: ts("deleted_at"),
}, (t) => [index("ix_projects_owner_id").on(t.owner_id)]);

export const designProfiles = pgTable("design_profiles", {
  project_id: varchar("project_id", { length: 36 }).primaryKey().references(() => projects.id),
  profile_json: jsonb("profile_json").$type<Record<string, unknown>>().notNull().default({}),
  scanned_files: integer("scanned_files").notNull().default(0),
  updated_at: ts("updated_at").notNull().defaultNow().$defaultFn(now).$onUpdate(now),
});

export const styles = pgTable("styles", {
  id: id(),
  owner_id: userRef("owner_id").notNull(),
  name: varchar("name", { length: 120 }).notNull(),
  description: text("description").notNull().default(""),
  source_project_id: varchar("source_project_id", { length: 36 }).references(() => projects.id),
  profile_json: jsonb("profile_json").$type<Record<string, unknown>>().notNull().default({}),
  version: integer("version").notNull().default(1),
  visibility: varchar("visibility", { length: 20 }).notNull().default("private"), // private | everyone
  is_official: boolean("is_official").notNull().default(false),
  created_at: createdAt(),
  updated_at: ts("updated_at").notNull().defaultNow().$defaultFn(now).$onUpdate(now),
  deleted_at: ts("deleted_at"),
}, (t) => [index("ix_styles_owner_id").on(t.owner_id)]);

// Kits: the only colours, fonts, sizes and widgets a kit chat may use. One kit = one layer
// (shared, module or app) of a Flutter monorepo; an app kit lists the layers it builds on.
export const kits = pgTable("kits", {
  id: id(),
  owner_id: userRef("owner_id").notNull(),
  name: varchar("name", { length: 120 }).notNull(),
  description: text("description").notNull().default(""),
  layer: varchar("layer", { length: 10 }).notNull().default("app"), // shared | module | app
  app: varchar("app", { length: 80 }).notNull().default(""),
  module: varchar("module", { length: 80 }).notNull().default(""),
  parent_ids: jsonb("parent_ids").$type<string[]>().notNull().$defaultFn(() => []),
  visibility: varchar("visibility", { length: 20 }).notNull().default("private"), // private | everyone
  is_official: boolean("is_official").notNull().default(false),
  latest_version: integer("latest_version").notNull().default(0),
  created_at: createdAt(),
  updated_at: ts("updated_at").notNull().$defaultFn(now).$onUpdate(now),
  deleted_at: ts("deleted_at"),
}, (t) => [index("ix_kits_owner_id").on(t.owner_id)]);

// Versions are never changed after they are written; files live under STORAGE_DIR/kits/<kit>/<version>/.
export const kitVersions = pgTable("kit_versions", {
  id: id(),
  kit_id: varchar("kit_id", { length: 36 }).notNull().references(() => kits.id),
  version: integer("version").notNull(),
  manifest_json: jsonb("manifest_json").$type<Record<string, unknown>>().notNull().default({}),
  storage_path: varchar("storage_path", { length: 500 }).notNull().default(""),
  created_by: userRef("created_by").notNull(),
  created_at: createdAt(),
}, (t) => [uniqueIndex("ux_kit_versions_kit_version").on(t.kit_id, t.version)]);

export const chats = pgTable("chats", {
  id: id(),
  user_id: userRef("user_id").notNull(),
  project_id: varchar("project_id", { length: 36 }).references(() => projects.id),
  style_id: varchar("style_id", { length: 36 }).references(() => styles.id),
  // Kit chats follow the strict workflow; kit_id null = quick mode.
  kit_id: varchar("kit_id", { length: 36 }).references(() => kits.id),
  kit_version: integer("kit_version"),
  // The version of every kit layer the chat follows, { kitId: version }; the app kit's own is kit_version too.
  kit_layers: jsonb("kit_layers").$type<Record<string, number>>(),
  stage: varchar("stage", { length: 20 }).notNull().default(""), // "" | requirement | analysis | screen_plan | build | check | approved
  title: varchar("title", { length: 200 }).notNull(),
  input_kind: varchar("input_kind", { length: 20 }).notNull().default("text"),
  archived: boolean("archived").notNull().default(false),
  created_at: createdAt(),
  updated_at: ts("updated_at").notNull().defaultNow().$defaultFn(now),
  deleted_at: ts("deleted_at"),
}, (t) => [index("ix_chats_user_updated").on(t.user_id, t.updated_at), index("ix_chats_style_id").on(t.style_id)]);

export const messages = pgTable("messages", {
  id: id(),
  chat_id: varchar("chat_id", { length: 36 }).notNull().references(() => chats.id),
  sender: varchar("sender", { length: 10 }).notNull(), // user | ai
  text: text("text").notNull().default(""),
  revision_id: varchar("revision_id", { length: 36 }),
  error: text("error").notNull().default(""),
  // A design plan waiting for approval: summary, questions, status, answers.
  plan_json: jsonb("plan_json").$type<Record<string, unknown> | null>(),
  // A kit chat's screen plan: screens, kit widgets per screen, new widgets to approve.
  screen_plan_json: jsonb("screen_plan_json").$type<Record<string, unknown> | null>(),
  created_at: createdAt(),
}, (t) => [index("ix_messages_chat_time").on(t.chat_id, t.created_at)]);

export const attachments = pgTable("attachments", {
  id: id(),
  message_id: varchar("message_id", { length: 36 }).references(() => messages.id),
  user_id: userRef("user_id").notNull(),
  file_name: varchar("file_name", { length: 255 }).notNull(),
  mime: varchar("mime", { length: 120 }).notNull().default("application/octet-stream"),
  size_bytes: integer("size_bytes").notNull().default(0),
  storage_path: varchar("storage_path", { length: 500 }).notNull().default(""),
  text_excerpt: text("text_excerpt").notNull().default(""),
  created_at: createdAt(),
}, (t) => [index("ix_attachments_message_id").on(t.message_id), index("ix_attachments_user_id").on(t.user_id)]);

export const revisions = pgTable("revisions", {
  id: id(),
  chat_id: varchar("chat_id", { length: 36 }).notNull().references(() => chats.id),
  label: varchar("label", { length: 4 }).notNull(),
  note: varchar("note", { length: 255 }).notNull().default(""),
  // Rows imported from the FastAPI database may still hold HTML here; new rows use file_path.
  html: text("html").notNull().default(""),
  file_path: varchar("file_path", { length: 500 }).notNull().default(""),
  sha256: varchar("sha256", { length: 64 }).notNull().default(""),
  size_bytes: integer("size_bytes").notNull().default(0),
  model: varchar("model", { length: 120 }).notNull().default(""),
  seconds: doublePrecision("seconds").notNull().default(0),
  is_alternative: boolean("is_alternative").notNull().default(false),
  // Kit chats: which screen this is, its rule report, and whether the owner approved it.
  screen: varchar("screen", { length: 120 }),
  report_json: jsonb("report_json").$type<Record<string, unknown>[] | null>(),
  rules_ok: boolean("rules_ok").notNull().default(true),
  approved_at: ts("approved_at"),
  created_by: userRef("created_by").notNull(),
  created_at: createdAt(),
}, (t) => [index("ix_revisions_chat_id").on(t.chat_id)]);

export const llmProviders = pgTable("llm_providers", {
  id: id(),
  name: varchar("name", { length: 120 }).notNull(),
  kind: varchar("kind", { length: 40 }).notNull(),
  base_url: varchar("base_url", { length: 500 }).notNull(),
  model: varchar("model", { length: 200 }).notNull(),
  api_key_encrypted: text("api_key_encrypted").notNull().default(""),
  settings_json: jsonb("settings_json").$type<Record<string, unknown>>().notNull().default({}),
  is_active: boolean("is_active").notNull().default(false),
  created_by: userRef("created_by"),
  updated_at: ts("updated_at").notNull().defaultNow().$defaultFn(now).$onUpdate(now),
});

export const auditLogs = pgTable("audit_logs", {
  id: id(),
  actor_id: userRef("actor_id"),
  action: varchar("action", { length: 60 }).notNull(),
  target_type: varchar("target_type", { length: 40 }).notNull().default(""),
  target_id: varchar("target_id", { length: 36 }).notNull().default(""),
  before_json: jsonb("before_json").$type<Record<string, unknown> | null>(),
  after_json: jsonb("after_json").$type<Record<string, unknown> | null>(),
  ip: varchar("ip", { length: 64 }).notNull().default(""),
  created_at: createdAt(),
}, (t) => [
  index("ix_audit_logs_actor_id").on(t.actor_id),
  index("ix_audit_logs_action").on(t.action),
  index("ix_audit_logs_created_at").on(t.created_at),
]);

export const appSettings = pgTable("app_settings", {
  key: varchar("key", { length: 60 }).primaryKey(),
  value_json: jsonb("value_json").$type<unknown>(),
  updated_by: userRef("updated_by"),
  updated_at: ts("updated_at").notNull().defaultNow().$defaultFn(now).$onUpdate(now),
});

export const emailOutbox = pgTable("email_outbox", {
  id: id(),
  to_email: varchar("to_email", { length: 254 }).notNull(),
  template: varchar("template", { length: 60 }).notNull(),
  payload_json: jsonb("payload_json").$type<Record<string, unknown>>().notNull().default({}),
  status: varchar("status", { length: 20 }).notNull().default("queued"), // queued | sent | failed
  attempts: integer("attempts").notNull().default(0),
  sent_at: ts("sent_at"),
  created_at: createdAt(),
});

export const passwordResets = pgTable("password_resets", {
  id: id(),
  user_id: userRef("user_id").notNull(),
  token_hash: varchar("token_hash", { length: 64 }).notNull(),
  expires_at: ts("expires_at").notNull(),
  used_at: ts("used_at"),
});

export const chatShares = pgTable("chat_shares", {
  id: id(),
  chat_id: varchar("chat_id", { length: 36 }).notNull().references(() => chats.id),
  user_id: userRef("user_id").notNull(),
  permission: varchar("permission", { length: 20 }).notNull().default("view"), // view | comment
  created_by: userRef("created_by").notNull(),
  created_at: createdAt(),
  revoked_at: ts("revoked_at"),
}, (t) => [index("ix_chat_shares_chat_id").on(t.chat_id), index("ix_chat_shares_user").on(t.user_id, t.revoked_at)]);

export const comments = pgTable("comments", {
  id: id(),
  chat_id: varchar("chat_id", { length: 36 }).notNull().references(() => chats.id),
  revision: varchar("revision", { length: 4 }),
  parent_id: varchar("parent_id", { length: 36 }).references((): AnyPgColumn => comments.id),
  author_id: userRef("author_id").notNull(),
  body: text("body").notNull(),
  x: doublePrecision("x"),
  y: doublePrecision("y"),
  resolved_at: ts("resolved_at"),
  resolved_by: userRef("resolved_by"),
  created_at: createdAt(),
  deleted_at: ts("deleted_at"),
}, (t) => [index("ix_comments_chat_time").on(t.chat_id, t.created_at)]);

export type User = typeof users.$inferSelect;
export type Revision = typeof revisions.$inferSelect;
export type Chat = typeof chats.$inferSelect;
