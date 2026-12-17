import { z } from "zod";

export const KitImportIn = z.object({ zip: z.string().min(1), visibility: z.enum(["private", "everyone"]).optional(), kit_id: z.string().nullable().optional() });
export const KitVersionIn = z.object({ files: z.record(z.string(), z.string()).default({}), remove: z.array(z.string()).default([]) });
export const KitPatch = z.object({ name: z.string().min(1).max(120).nullable().optional(), description: z.string().nullable().optional(), visibility: z.enum(["private", "everyone"]).nullable().optional() });
