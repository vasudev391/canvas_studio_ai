/**
 * The shape of a kit: the only colours, fonts, sizes and widgets a screen may use.
 * A kit is one layer (shared, module or app) of NJ's Flutter monorepo.
 */
import { z } from "zod";

export type Layer = "shared" | "module" | "app";
export const LAYERS: Layer[] = ["shared", "module", "app"];

const hex = z
  .string()
  .regex(/^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/, "Colours must be hex like #0B4EA2")
  .transform((v) => v.toUpperCase());

export const TokensSchema = z.object({
  colors: z.array(z.object({ name: z.string().min(1), hex, use: z.string().default("") })).default([]),
  fonts: z.array(z.object({ family: z.string().min(1), weights: z.array(z.number()).default([400]) })).default([]),
  type: z
    .array(z.object({ name: z.string(), size: z.number().positive(), weight: z.number().default(400), line_height: z.number().default(0) }))
    .default([]),
  spacing: z.array(z.number().nonnegative()).default([]),
  radius: z.array(z.number().nonnegative()).default([]),
  shadows: z.array(z.object({ name: z.string(), css: z.string() })).default([]),
  borders: z.array(z.object({ name: z.string(), css: z.string() })).default([]),
});
export type Tokens = z.infer<typeof TokensSchema>;

const LayerSchema = z.enum(["shared", "module", "app"]);

export const WidgetMetaSchema = z.object({
  name: z.string().min(1),
  kind: z.string().default("Widget"),
  when_to_use: z.string().default(""),
  options: z.record(z.string(), z.array(z.string())).default({}),
  required: z.array(z.string()).default([]),
  layer: LayerSchema.default("shared"),
  source: z.string().default(""),
  deviations: z.array(z.string()).optional(),
});
export type WidgetMeta = z.infer<typeof WidgetMetaSchema>;

export const KitManifestSchema = z.object({
  id: z.string().default(""),
  name: z.string().min(1),
  version: z.number().int().default(1),
  layer: LayerSchema,
  app: z.string().optional(),
  module: z.string().optional(),
  tokens: TokensSchema,
  widgets: z.array(WidgetMetaSchema).default([]),
  rules: z.array(z.object({ id: z.string(), text: z.string(), from: z.string().default("") })).default([]),
  patterns: z
    .array(z.object({ name: z.string(), description: z.string().default(""), widgets: z.array(z.string()).default([]), screenshot: z.string().optional() }))
    .default([]),
  fonts: z.array(z.object({ family: z.string(), weight: z.number().default(400), file: z.string() })).default([]),
});
export type KitManifest = z.infer<typeof KitManifestSchema>;

/** A value plus the layer it came from, so reports can say "from the insurance module". */
type From<T> = T & { from: Layer };

export interface ResolvedKit {
  name: string;
  layers: { id: string; version: number; layer: Layer }[];
  tokens: {
    colors: From<Tokens["colors"][number]>[];
    fonts: From<Tokens["fonts"][number]>[];
    type: From<Tokens["type"][number]>[];
    spacing: number[];
    radius: number[];
    shadows: From<Tokens["shadows"][number]>[];
    borders: From<Tokens["borders"][number]>[];
  };
  widgets: WidgetMeta[];
  rules: KitManifest["rules"];
  patterns: KitManifest["patterns"];
  fonts: KitManifest["fonts"];
}

export const emptyTokens = (): Tokens => ({ colors: [], fonts: [], type: [], spacing: [], radius: [], shadows: [], borders: [] });

/** One screen of an approved screen plan. */
export interface ScreenPlanItem {
  name: string;
  purpose: string;
  widgets: string[];
  patterns: string[];
  new_widgets: string[];
}

/** A widget the kit doesn't have, proposed by the model; built from kit tokens only. */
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
  status: "waiting" | "approved";
  problems: string[];
}
