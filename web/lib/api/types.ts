/** Shapes the API returns (see server/studio/json.ts and server/users/json.ts). */

export interface User {
  id: string;
  name: string;
  email: string;
  role: string;
  status: string;
  department: string;
  must_change_password: boolean;
}

export interface Attachment {
  id: string;
  name: string;
  mime: string;
  size: number;
}

export interface PlanScreen {
  name: string;
  purpose: string;
}

export interface Plan {
  summary: string;
  from_images: string;
  screens: PlanScreen[];
  approach: string;
  questions: { question: string; options: string[] }[];
  status: string; // "waiting" | "approved"
  answers: string[];
}

export interface Message {
  id: string;
  sender: "user" | "ai";
  text: string;
  revision: string | null;
  attachments: Attachment[];
  error: boolean;
  created_at: string;
  plan: Plan | null;
  /** Kit chats: the screens the model plans to build, waiting for the owner's sign-off. */
  screen_plan?: ScreenPlan | null;
}

export interface Revision {
  id: string; // the label: A, B, C…
  revision_id: string;
  note: string;
  created_at: string;
  html: string;
  view_url: string;
  download_url: string;
  model: string;
  seconds: number;
  alternative: boolean;
  /** Kit chats: the screen this version is of, the kit check, and the owner's sign-off. */
  screen?: string | null;
  report?: Check[] | null;
  rules_ok?: boolean;
  approved?: boolean;
  revision_uuid?: string;
}

export interface ChatSummary {
  id: string;
  title: string;
  project_id: string | null;
  style_id: string | null;
  style_name?: string;
  style_removed?: boolean;
  input: string;
  updated_at: string;
  archived: boolean;
  /** Kit chats follow a design kit through fixed stages; other chats have kit_id null. */
  kit_id?: string | null;
  kit_version?: number | null;
  kit_name?: string;
  kit_latest?: number;
  /** This kit or a layer under it has a version the chat isn't on. */
  kit_newer?: boolean;
  kit_removed?: boolean;
  stage?: string;
}

export interface Chat extends ChatSummary {
  messages: Message[];
  revisions: Revision[];
}

export interface Project {
  id: string;
  name: string;
  widget_count: number;
  chat_count: number;
  state_management: string;
  created_at: string;
}

export interface Providers {
  providers: { id: string; name: string; model: string; base_url: string; kind: string; has_api_key: boolean; vision?: boolean }[];
  active_id: string | null;
}

export interface Usage {
  month_used: number;
  month_limit: number;
  day_used: number;
  day_limit: number;
}

/** A file sent with a request: images as data URLs, text files as text. */
export interface FileIn {
  name: string;
  mime: string;
  text?: string | null;
  data_url?: string | null;
}

export interface Style {
  id: string;
  name: string;
  description: string;
  owner_id: string;
  owner_name: string;
  source_project_id: string | null;
  profile: Record<string, unknown>;
  version: number;
  visibility: "private" | "everyone";
  is_official: boolean;
  use_count: number;
  created_at: string;
  updated_at: string;
}

export interface Share {
  id: string;
  user_id: string;
  email: string;
  name: string;
  permission: "view" | "comment";
  created_at: string;
}

export interface Comment {
  id: string;
  chat_id: string;
  revision: string | null;
  parent_id: string | null;
  author_id: string;
  author_name: string;
  author_email: string;
  body: string;
  resolved: boolean;
  created_at: string;
}

export interface SharedChat extends ChatSummary {
  permission: "view" | "comment";
  owner_name: string;
  owner_email: string;
  current: string | null;
}

/** One line of the kit checker's report. */
export interface Check {
  check: string;
  status: "pass" | "warn" | "fail";
  detail: string;
  where: string;
}

export interface ScreenPlanItem {
  name: string;
  purpose: string;
  widgets: string[];
  patterns: string[];
  new_widgets: string[];
}

export interface NewWidget {
  name: string;
  why: string;
  kind: string;
  tokens_used: string[];
  status: "waiting" | "approved" | "rejected";
}

export interface ScreenPlan {
  screens: ScreenPlanItem[];
  new_widgets: NewWidget[];
  status: "waiting" | "approved" | "replaced";
  problems: string[];
}

export type Layer = "shared" | "module" | "app";

/** A design kit: one layer (shared, module or app) of the Flutter code's colours, type, widgets and rules. */
export interface Kit {
  id: string;
  name: string;
  description: string;
  layer: Layer;
  app: string | null;
  module: string | null;
  parent_ids: string[];
  owner_id: string;
  owner_name: string;
  visibility: "private" | "everyone";
  is_official: boolean;
  latest_version: number;
  created_at: string;
  updated_at: string;
}

export interface KitTokens {
  colors: { name: string; hex: string; use: string }[];
  fonts: { family: string; weights: number[] }[];
  type: { name: string; size: number; weight: number; line_height: number }[];
  spacing: number[];
  radius: number[];
  shadows: { name: string; css: string }[];
  borders: { name: string; css: string }[];
}

export interface KitManifest {
  name: string;
  layer: Layer;
  tokens: KitTokens;
  widgets: { name: string; kind: string; when_to_use: string; layer: Layer; source: string }[];
  rules: { id: string; text: string; from: string }[];
  patterns: { name: string; description: string; widgets: string[]; screenshot?: string }[];
  fonts: { family: string; weight: number; file: string }[];
}

export interface KitDetail extends Kit {
  version: number;
  manifest: KitManifest | null;
  files: string[];
}

export interface DraftPackage {
  name: string;
  root: string;
  role: Layer;
  deps: string[];
  files: string[];
  widgets: { name: string; rules_ok: boolean }[];
  screens: { name: string; file: string; widgets: string[]; purpose: string }[];
  notes: string[];
}

/** Stage 0: the model reading the Flutter code to draft kits. */
export interface KitDraft {
  id: string;
  status: "running" | "ready" | "failed" | "published";
  error: string;
  step: string;
  done: number;
  total: number;
  packages: DraftPackage[];
  kit_ids: string[];
}
