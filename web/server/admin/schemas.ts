import { z } from "zod";

const int = (min: number, max: number) => z.coerce.number().int().min(min).max(max);
export const pageQuery = (size = 50) => z.object({ page: int(1, 1_000_000).default(1), size: int(1, 100).default(size) });

export const UsersQuery = pageQuery().extend({ status: z.string().optional(), role: z.string().optional(), q: z.string().optional() });
export const OverviewQuery = z.object({ days: int(1, 365).default(30) });
export const PromptsQuery = pageQuery().extend({ q: z.string().optional(), user: z.string().optional(), from: z.string().optional(), to: z.string().optional() });
export const AuditQuery = pageQuery().extend({ actor: z.string().optional(), action: z.string().optional(), from: z.string().optional(), to: z.string().optional() });

export const UserPatch = z.object({
  role: z.enum(["user", "admin", "super_admin"]).nullable().optional(),
  name: z.string().min(1).max(120).nullable().optional(),
  department: z.string().max(120).nullable().optional(),
});

export const LimitsIn = z.object({
  plan_id: z.string().nullable().optional(),
  monthly_override: z.number().int().min(0).max(100000).nullable().optional(),
  daily_override: z.number().int().min(0).max(10000).nullable().optional(),
  allowed_provider_ids: z.array(z.string()).nullable().optional(),
});
export type LimitsInput = z.infer<typeof LimitsIn>;

export const TopupIn = z.object({ extra_generations: z.number().int().min(1).max(100000), reason: z.string().max(255).default("") });

export const PlansIn = z.array(
  z.object({
    id: z.string().nullable().optional(),
    name: z.string().max(60),
    monthly_generations: z.number().int().min(0).max(100000),
    daily_generations: z.number().int().min(0).max(10000),
    max_upload_mb: z.number().int().min(1).max(500),
    is_default: z.boolean().default(false),
  }),
);

export const SettingsIn = z.object({
  signup_open: z.boolean().nullable().optional(),
  allowed_domains: z.array(z.string()).nullable().optional(),
  retention_days: z.number().int().min(7).max(3650).nullable().optional(),
});
