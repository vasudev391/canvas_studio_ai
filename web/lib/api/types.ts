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
}

export interface Providers {
  providers: { id: string; name: string; model: string; vision?: boolean }[];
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
