/**
 * Every table, ported one to one from backend/app/models (FastAPI). Column names stay
 * snake_case so the JSON the API returns keeps the shapes the Flutter app reads.
 *
 * MySQL 8 (utf8mb4). Ids and timestamps are set by the app (UTC, millisecond precision),
 * so a row's values are known without reading it back: MySQL has no INSERT ... RETURNING.
 */
import {
  boolean,
  datetime,
  double,
  index,
  int,
  json,
  longtext,
  mediumtext,
  mysqlTable,
  text,
  varchar,
  type AnyMySqlColumn,
  uniqueIndex,
} from "drizzle-orm/mysql-core";
import { stamp } from "../clock";

const id = () =>
  varchar("id", { length: 36 })
    .primaryKey()
    .$defaultFn(() => crypto.randomUUID());
const ts = (name: string) => datetime(name, { mode: "date", fsp: 3 });
const now = () => stamp();
const createdAt = () => ts("created_at").notNull().$defaultFn(now);
const userRef = (name: string) => varchar(name, { length: 36 }).references((): AnyMySqlColumn => users.id);
const jsonObject = (name: string) => json(name).$type<Record<string, unknown>>().notNull().$defaultFn(() => ({}));

export const users = mysqlTable("users", {
  id: id(),
  email: varchar("email", { length: 254 }).notNull().unique(),
  name: varchar("name", { length: 120 }).notNull(),
  password_hash: varchar("password_hash", { length: 255 }).notNull(),
  role: varchar("role", { length: 20 }).notNull().default("user"), // user | admin | super_admin
  status: varchar("status", { length: 20 }).notNull().default("pending"), // pending | active | disabled | rejected
  department: varchar("department", { length: 120 }).notNull().default(""),
  reason: text("reason").notNull().$defaultFn(() => ""),
  must_change_password: boolean("must_change_password").notNull().default(false),
  failed_logins: int("failed_logins").notNull().default(0),
  locked_until: ts("locked_until"),
  approved_by: userRef("approved_by"),
  approved_at: ts("approved_at"),
  last_login_at: ts("last_login_at"),
  last_active_at: ts("last_active_at"),
  created_at: createdAt(),
  deleted_at: ts("deleted_at"),
}, (t) => [index("ix_users_status").on(t.status)]);

export const refreshTokens = mysqlTable("refresh_tokens", {
  id: id(),
  user_id: userRef("user_id").notNull(),
  token_hash: varchar("token_hash", { length: 64 }).notNull().unique(),
  expires_at: ts("expires_at").notNull(),
  revoked_at: ts("revoked_at"),
  user_agent: varchar("user_agent", { length: 255 }).notNull().default(""),
  ip: varchar("ip", { length: 64 }).notNull().default(""),
  created_at: createdAt(),
}, (t) => [index("ix_refresh_tokens_user_id").on(t.user_id)]);

export const loginEvents = mysqlTable("login_events", {
  id: id(),
  user_id: userRef("user_id"),
  email_tried: varchar("email_tried", { length: 254 }).notNull(),
  success: boolean("success").notNull(),
  reason: varchar("reason", { length: 120 }).notNull().default(""),
  ip: varchar("ip", { length: 64 }).notNull().default(""),
  user_agent: varchar("user_agent", { length: 255 }).notNull().default(""),
  created_at: createdAt(),
}, (t) => [index("ix_login_events_user_id").on(t.user_id)]);

export const usagePlans = mysqlTable("usage_plans", {
  id: id(),
  name: varchar("name", { length: 60 }).notNull(),
  monthly_generations: int("monthly_generations").notNull(),
  daily_generations: int("daily_generations").notNull(),
  max_upload_mb: int("max_upload_mb").notNull(),
  is_default: boolean("is_default").notNull().default(false),
});

export const userLimits = mysqlTable("user_limits", {
  user_id: varchar("user_id", { length: 36 }).primaryKey().references(() => users.id),
  plan_id: varchar("plan_id", { length: 36 }).references(() => usagePlans.id),
  monthly_override: int("monthly_override"),
  daily_override: int("daily_override"),
  allowed_provider_ids: json("allowed_provider_ids").$type<string[] | null>(),
  updated_by: userRef("updated_by"),
  updated_at: ts("updated_at").notNull().$defaultFn(now).$onUpdate(now),
  // Set by "reset today": usage before this moment does not count toward today's cap.
  day_reset_at: ts("day_reset_at"),
});

export const usageTopups = mysqlTable("usage_topups", {
  id: id(),
  user_id: userRef("user_id").notNull(),
  month: varchar("month", { length: 7 }).notNull(), // YYYY-MM (IST)
  extra_generations: int("extra_generations").notNull(),
  reason: varchar("reason", { length: 255 }).notNull().default(""),
  granted_by: userRef("granted_by"),
  created_at: createdAt(),
}, (t) => [index("ix_usage_topups_user_id").on(t.user_id)]);

export const usageEvents = mysqlTable("usage_events", {
  id: id(),
  user_id: userRef("user_id").notNull(),
  chat_id: varchar("chat_id", { length: 36 }),
  provider_id: varchar("provider_id", { length: 36 }),
  model: varchar("model", { length: 120 }).notNull().default(""),
  kind: varchar("kind", { length: 20 }).notNull(), // generate | srs | test
  success: boolean("success").notNull(),
  error: text("error").notNull().$defaultFn(() => ""),
  prompt_tokens: int("prompt_tokens").notNull().default(0),
  completion_tokens: int("completion_tokens").notNull().default(0),
  seconds: double("seconds").notNull().default(0),
  created_at: createdAt(),
}, (t) => [index("ix_usage_user_time").on(t.user_id, t.created_at)]);

export const projects = mysqlTable("projects", {
  id: id(),
  owner_id: userRef("owner_id").notNull(),
  name: varchar("name", { length: 200 }).notNull(),
  state_management: varchar("state_management", { length: 60 }).notNull().default(""),
  widget_count: int("widget_count").notNull().default(0),
  created_at: createdAt(),
  deleted_at: ts("deleted_at"),
}, (t) => [index("ix_projects_owner_id").on(t.owner_id)]);

export const designProfiles = mysqlTable("design_profiles", {
  project_id: varchar("project_id", { length: 36 }).primaryKey().references(() => projects.id),
  profile_json: jsonObject("profile_json"),
  scanned_files: int("scanned_files").notNull().default(0),
  updated_at: ts("updated_at").notNull().$defaultFn(now).$onUpdate(now),
});

export const styles = mysqlTable("styles", {
  id: id(),
  owner_id: userRef("owner_id").notNull(),
  name: varchar("name", { length: 120 }).notNull(),
  description: text("description").notNull().$defaultFn(() => ""),
  source_project_id: varchar("source_project_id", { length: 36 }).references(() => projects.id),
  profile_json: jsonObject("profile_json"),
  version: int("version").notNull().default(1),
  visibility: varchar("visibility", { length: 20 }).notNull().default("private"), // private | everyone
  is_official: boolean("is_official").notNull().default(false),
  created_at: createdAt(),
  updated_at: ts("updated_at").notNull().$defaultFn(now).$onUpdate(now),
  deleted_at: ts("deleted_at"),
}, (t) => [index("ix_styles_owner_id").on(t.owner_id)]);

// Kits: the only colours, fonts, sizes and widgets a kit chat may use. One kit = one layer
// (shared, module or app) of a Flutter monorepo; an app kit lists the layers it builds on.
export const kits = mysqlTable("kits", {
  id: id(),
  owner_id: userRef("owner_id").notNull(),
  name: varchar("name", { length: 120 }).notNull(),
  description: text("description").notNull().$defaultFn(() => ""),
  layer: varchar("layer", { length: 10 }).notNull().default("app"), // shared | module | app
  app: varchar("app", { length: 80 }).notNull().default(""),
  module: varchar("module", { length: 80 }).notNull().default(""),
  parent_ids: json("parent_ids").$type<string[]>().notNull().$defaultFn(() => []),
  visibility: varchar("visibility", { length: 20 }).notNull().default("private"), // private | everyone
  is_official: boolean("is_official").notNull().default(false),
  latest_version: int("latest_version").notNull().default(0),
  created_at: createdAt(),
  updated_at: ts("updated_at").notNull().$defaultFn(now).$onUpdate(now),
  deleted_at: ts("deleted_at"),
}, (t) => [index("ix_kits_owner_id").on(t.owner_id)]);

// Versions are never changed after they are written; files live under STORAGE_DIR/kits/<kit>/<version>/.
export const kitVersions = mysqlTable("kit_versions", {
  id: id(),
  kit_id: varchar("kit_id", { length: 36 }).notNull().references(() => kits.id),
  version: int("version").notNull(),
  manifest_json: jsonObject("manifest_json"),
  storage_path: varchar("storage_path", { length: 500 }).notNull().default(""),
  created_by: userRef("created_by").notNull(),
  created_at: createdAt(),
}, (t) => [uniqueIndex("ux_kit_versions_kit_version").on(t.kit_id, t.version)]);

export const chats = mysqlTable("chats", {
  id: id(),
  user_id: userRef("user_id").notNull(),
  project_id: varchar("project_id", { length: 36 }).references(() => projects.id),
  style_id: varchar("style_id", { length: 36 }).references(() => styles.id),
  // Kit chats follow the strict workflow; kit_id null = quick mode.
  kit_id: varchar("kit_id", { length: 36 }).references(() => kits.id),
  kit_version: int("kit_version"),
  // The version of every kit layer the chat follows, { kitId: version }; the app kit's own is kit_version too.
  kit_layers: json("kit_layers").$type<Record<string, number>>(),
  stage: varchar("stage", { length: 20 }).notNull().default(""), // "" | requirement | analysis | screen_plan | build | check | approved
  title: varchar("title", { length: 200 }).notNull(),
  input_kind: varchar("input_kind", { length: 20 }).notNull().default("text"),
  archived: boolean("archived").notNull().default(false),
  created_at: createdAt(),
  updated_at: ts("updated_at").notNull().$defaultFn(now),
  deleted_at: ts("deleted_at"),
}, (t) => [index("ix_chats_user_updated").on(t.user_id, t.updated_at), index("ix_chats_style_id").on(t.style_id)]);

export const messages = mysqlTable("messages", {
  id: id(),
  chat_id: varchar("chat_id", { length: 36 }).notNull().references(() => chats.id),
  sender: varchar("sender", { length: 10 }).notNull(), // user | ai
  text: mediumtext("text").notNull().$defaultFn(() => ""),
  revision_id: varchar("revision_id", { length: 36 }),
  error: text("error").notNull().$defaultFn(() => ""),
  // A design plan waiting for approval: summary, questions, status, answers.
  plan_json: json("plan_json").$type<Record<string, unknown> | null>(),
  // A kit chat's screen plan: screens, kit widgets per screen, new widgets to approve.
  screen_plan_json: json("screen_plan_json").$type<Record<string, unknown> | null>(),
  created_at: createdAt(),
}, (t) => [index("ix_messages_chat_time").on(t.chat_id, t.created_at)]);

export const attachments = mysqlTable("attachments", {
  id: id(),
  message_id: varchar("message_id", { length: 36 }).references(() => messages.id),
  user_id: userRef("user_id").notNull(),
  file_name: varchar("file_name", { length: 255 }).notNull(),
  mime: varchar("mime", { length: 120 }).notNull().default("application/octet-stream"),
  size_bytes: int("size_bytes").notNull().default(0),
  storage_path: varchar("storage_path", { length: 500 }).notNull().default(""),
  text_excerpt: mediumtext("text_excerpt").notNull().$defaultFn(() => ""),
  created_at: createdAt(),
}, (t) => [index("ix_attachments_message_id").on(t.message_id), index("ix_attachments_user_id").on(t.user_id)]);

export const revisions = mysqlTable("revisions", {
  id: id(),
  chat_id: varchar("chat_id", { length: 36 }).notNull().references(() => chats.id),
  label: varchar("label", { length: 4 }).notNull(),
  note: varchar("note", { length: 255 }).notNull().default(""),
  // Rows imported from the FastAPI database may still hold HTML here; new rows use file_path.
  html: longtext("html").notNull().$defaultFn(() => ""),
  file_path: varchar("file_path", { length: 500 }).notNull().default(""),
  sha256: varchar("sha256", { length: 64 }).notNull().default(""),
  size_bytes: int("size_bytes").notNull().default(0),
  model: varchar("model", { length: 120 }).notNull().default(""),
  seconds: double("seconds").notNull().default(0),
  is_alternative: boolean("is_alternative").notNull().default(false),
  // Kit chats: which screen this is, its rule report, and whether the owner approved it.
  screen: varchar("screen", { length: 120 }),
  report_json: json("report_json").$type<Record<string, unknown>[] | null>(),
  rules_ok: boolean("rules_ok").notNull().default(true),
  approved_at: ts("approved_at"),
  created_by: userRef("created_by").notNull(),
  created_at: createdAt(),
}, (t) => [index("ix_revisions_chat_id").on(t.chat_id)]);

export const llmProviders = mysqlTable("llm_providers", {
  id: id(),
  name: varchar("name", { length: 120 }).notNull(),
  kind: varchar("kind", { length: 40 }).notNull(),
  base_url: varchar("base_url", { length: 500 }).notNull(),
  model: varchar("model", { length: 200 }).notNull(),
  api_key_encrypted: text("api_key_encrypted").notNull().$defaultFn(() => ""),
  settings_json: jsonObject("settings_json"),
  is_active: boolean("is_active").notNull().default(false),
  created_by: userRef("created_by"),
  updated_at: ts("updated_at").notNull().$defaultFn(now).$onUpdate(now),
});

export const auditLogs = mysqlTable("audit_logs", {
  id: id(),
  actor_id: userRef("actor_id"),
  action: varchar("action", { length: 60 }).notNull(),
  target_type: varchar("target_type", { length: 40 }).notNull().default(""),
  target_id: varchar("target_id", { length: 36 }).notNull().default(""),
  before_json: json("before_json").$type<Record<string, unknown> | null>(),
  after_json: json("after_json").$type<Record<string, unknown> | null>(),
  ip: varchar("ip", { length: 64 }).notNull().default(""),
  created_at: createdAt(),
}, (t) => [
  index("ix_audit_logs_actor_id").on(t.actor_id),
  index("ix_audit_logs_action").on(t.action),
  index("ix_audit_logs_created_at").on(t.created_at),
]);

export const appSettings = mysqlTable("app_settings", {
  key: varchar("key", { length: 60 }).primaryKey(),
  value_json: json("value_json").$type<unknown>(),
  updated_by: userRef("updated_by"),
  updated_at: ts("updated_at").notNull().$defaultFn(now).$onUpdate(now),
});

export const emailOutbox = mysqlTable("email_outbox", {
  id: id(),
  to_email: varchar("to_email", { length: 254 }).notNull(),
  template: varchar("template", { length: 60 }).notNull(),
  payload_json: jsonObject("payload_json"),
  status: varchar("status", { length: 20 }).notNull().default("queued"), // queued | sent | failed
  attempts: int("attempts").notNull().default(0),
  sent_at: ts("sent_at"),
  created_at: createdAt(),
});

export const passwordResets = mysqlTable("password_resets", {
  id: id(),
  user_id: userRef("user_id").notNull(),
  token_hash: varchar("token_hash", { length: 64 }).notNull(),
  expires_at: ts("expires_at").notNull(),
  used_at: ts("used_at"),
});

export const chatShares = mysqlTable("chat_shares", {
  id: id(),
  chat_id: varchar("chat_id", { length: 36 }).notNull().references(() => chats.id),
  user_id: userRef("user_id").notNull(),
  permission: varchar("permission", { length: 20 }).notNull().default("view"), // view | comment
  created_by: userRef("created_by").notNull(),
  created_at: createdAt(),
  revoked_at: ts("revoked_at"),
}, (t) => [index("ix_chat_shares_chat_id").on(t.chat_id), index("ix_chat_shares_user").on(t.user_id, t.revoked_at)]);

export const comments = mysqlTable("comments", {
  id: id(),
  chat_id: varchar("chat_id", { length: 36 }).notNull().references(() => chats.id),
  revision: varchar("revision", { length: 4 }),
  parent_id: varchar("parent_id", { length: 36 }).references((): AnyMySqlColumn => comments.id),
  author_id: userRef("author_id").notNull(),
  body: text("body").notNull(),
  x: double("x"),
  y: double("y"),
  resolved_at: ts("resolved_at"),
  resolved_by: userRef("resolved_by"),
  created_at: createdAt(),
  deleted_at: ts("deleted_at"),
}, (t) => [index("ix_comments_chat_time").on(t.chat_id, t.created_at)]);

export type User = typeof users.$inferSelect;
export type Revision = typeof revisions.$inferSelect;
export type Chat = typeof chats.$inferSelect;
export type Kit = typeof kits.$inferSelect;
export type KitVersion = typeof kitVersions.$inferSelect;
