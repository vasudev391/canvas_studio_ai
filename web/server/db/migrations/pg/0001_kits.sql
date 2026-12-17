CREATE TABLE "kit_versions" (
	"id" varchar(36) PRIMARY KEY NOT NULL,
	"kit_id" varchar(36) NOT NULL,
	"version" integer NOT NULL,
	"manifest_json" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"storage_path" varchar(500) DEFAULT '' NOT NULL,
	"created_by" varchar(36) NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE TABLE "kits" (
	"id" varchar(36) PRIMARY KEY NOT NULL,
	"owner_id" varchar(36) NOT NULL,
	"name" varchar(120) NOT NULL,
	"description" text DEFAULT '' NOT NULL,
	"layer" varchar(10) DEFAULT 'app' NOT NULL,
	"app" varchar(80) DEFAULT '' NOT NULL,
	"module" varchar(80) DEFAULT '' NOT NULL,
	"parent_ids" jsonb NOT NULL,
	"visibility" varchar(20) DEFAULT 'private' NOT NULL,
	"is_official" boolean DEFAULT false NOT NULL,
	"latest_version" integer DEFAULT 0 NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_at" timestamp with time zone NOT NULL,
	"deleted_at" timestamp with time zone
);
--> statement-breakpoint
ALTER TABLE "chats" ADD COLUMN "kit_id" varchar(36);--> statement-breakpoint
ALTER TABLE "chats" ADD COLUMN "kit_version" integer;--> statement-breakpoint
ALTER TABLE "chats" ADD COLUMN "stage" varchar(20) DEFAULT '' NOT NULL;--> statement-breakpoint
ALTER TABLE "messages" ADD COLUMN "screen_plan_json" jsonb;--> statement-breakpoint
ALTER TABLE "revisions" ADD COLUMN "screen" varchar(120);--> statement-breakpoint
ALTER TABLE "revisions" ADD COLUMN "report_json" jsonb;--> statement-breakpoint
ALTER TABLE "revisions" ADD COLUMN "rules_ok" boolean DEFAULT true NOT NULL;--> statement-breakpoint
ALTER TABLE "revisions" ADD COLUMN "approved_at" timestamp with time zone;--> statement-breakpoint
ALTER TABLE "kit_versions" ADD CONSTRAINT "kit_versions_kit_id_kits_id_fk" FOREIGN KEY ("kit_id") REFERENCES "public"."kits"("id") ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "kit_versions" ADD CONSTRAINT "kit_versions_created_by_users_id_fk" FOREIGN KEY ("created_by") REFERENCES "public"."users"("id") ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "kits" ADD CONSTRAINT "kits_owner_id_users_id_fk" FOREIGN KEY ("owner_id") REFERENCES "public"."users"("id") ON DELETE no action ON UPDATE no action;--> statement-breakpoint
CREATE UNIQUE INDEX "ux_kit_versions_kit_version" ON "kit_versions" USING btree ("kit_id","version");--> statement-breakpoint
CREATE INDEX "ix_kits_owner_id" ON "kits" USING btree ("owner_id");--> statement-breakpoint
ALTER TABLE "chats" ADD CONSTRAINT "chats_kit_id_kits_id_fk" FOREIGN KEY ("kit_id") REFERENCES "public"."kits"("id") ON DELETE no action ON UPDATE no action;