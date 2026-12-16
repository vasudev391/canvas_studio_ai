import { z } from "zod";

const visibility = z.enum(["private", "everyone"]);
const profile = z.record(z.string(), z.unknown());

export const StyleIn = z.object({
  name: z.string().min(1).max(120),
  description: z.string().max(2000).default(""),
  source_project_id: z.string().nullable().optional(),
  profile: profile.nullable().optional(),
  visibility: visibility.default("private"),
});

export const StylePatch = z.object({
  name: z.string().min(1).max(120).nullable().optional(),
  description: z.string().max(2000).nullable().optional(),
  profile: profile.nullable().optional(),
  visibility: visibility.nullable().optional(),
});

export const OfficialIn = z.object({ official: z.boolean() });

export const ShareIn = z.object({ email: z.string().max(254), permission: z.enum(["view", "comment"]).default("view") });

export const ForkIn = z.object({ revision: z.string().max(4).nullable().optional() });

export const CommentIn = z.object({
  body: z.string().max(4000),
  revision: z.string().max(4).nullable().optional(),
  parent_id: z.string().nullable().optional(),
  x: z.number().min(0).max(1).nullable().optional(),
  y: z.number().min(0).max(1).nullable().optional(),
});
