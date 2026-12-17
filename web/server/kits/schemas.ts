import { z } from "zod";

export const KitImportIn = z.object({ zip: z.string().min(1), visibility: z.enum(["private", "everyone"]).optional(), kit_id: z.string().nullable().optional() });
export const KitVersionIn = z.object({ files: z.record(z.string(), z.string()).default({}), remove: z.array(z.string()).default([]) });
export const KitPatch = z.object({ name: z.string().min(1).max(120).nullable().optional(), description: z.string().nullable().optional(), visibility: z.enum(["private", "everyone"]).nullable().optional() });

const LayerIn = z.enum(["shared", "module", "app"]);
export const DraftIn = z.object({
  files: z.array(z.object({ name: z.string(), text: z.string() })).min(1).max(20000),
  binaries: z.array(z.object({ name: z.string(), data_url: z.string() })).max(200).default([]),
  roles: z.record(z.string(), LayerIn).default({}),
  provider_id: z.string().nullable().optional(),
});
export const PublishIn = z.object({
  packages: z
    .array(z.object({ name: z.string(), include: z.boolean().optional(), role: LayerIn.nullable().optional(), files: z.record(z.string(), z.string()).optional() }))
    .default([]),
  visibility: z.enum(["private", "everyone"]).default("private"),
});
