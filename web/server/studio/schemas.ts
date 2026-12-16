import { z } from "zod";

export const FileIn = z.object({
  name: z.string().max(255),
  mime: z.string().max(120).default("application/octet-stream"),
  text: z.string().nullable().optional(),
  data_url: z.string().nullable().optional(),
});
export type FileInput = z.infer<typeof FileIn>;

export const ChatIn = z.object({
  title: z.string().max(200).default("Untitled"),
  project_id: z.string().nullable().optional(),
  style_id: z.string().nullable().optional(),
  input: z.string().default("prompt"),
});

export const ChatPatch = z.object({ title: z.string().max(200).nullable().optional(), archived: z.boolean().nullable().optional() });

export const GenerateIn = z.object({
  chat_id: z.string(),
  prompt: z.string().max(20000),
  provider_id: z.string().nullable().optional(),
  files: z.array(FileIn).default([]),
  // Approving a plan: build from it, with the answers to its questions.
  plan_message_id: z.string().nullable().optional(),
  answers: z.array(z.string()).max(20).default([]),
});

export const PlanIn = z.object({
  chat_id: z.string(),
  prompt: z.string().max(20000),
  provider_id: z.string().nullable().optional(),
  files: z.array(FileIn).default([]),
});

export const AnalyzeIn = z.object({ provider_id: z.string().nullable().optional(), file: FileIn });

export const ProjectIn = z.object({
  name: z.string().min(1).max(200),
  profile: z.record(z.string(), z.unknown()).nullable().optional(),
  state_management: z.string().default(""),
  files: z.array(FileIn).default([]),
});

export const WidgetPatch = z.object({ reuse: z.boolean() });
