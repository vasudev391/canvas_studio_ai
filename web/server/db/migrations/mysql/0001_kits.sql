CREATE TABLE `kit_versions` (
	`id` varchar(36) NOT NULL,
	`kit_id` varchar(36) NOT NULL,
	`version` int NOT NULL,
	`manifest_json` json NOT NULL,
	`storage_path` varchar(500) NOT NULL DEFAULT '',
	`created_by` varchar(36) NOT NULL,
	`created_at` datetime(3) NOT NULL,
	CONSTRAINT `kit_versions_id` PRIMARY KEY(`id`),
	CONSTRAINT `ux_kit_versions_kit_version` UNIQUE(`kit_id`,`version`)
);
--> statement-breakpoint
CREATE TABLE `kits` (
	`id` varchar(36) NOT NULL,
	`owner_id` varchar(36) NOT NULL,
	`name` varchar(120) NOT NULL,
	`description` text NOT NULL,
	`layer` varchar(10) NOT NULL DEFAULT 'app',
	`app` varchar(80) NOT NULL DEFAULT '',
	`module` varchar(80) NOT NULL DEFAULT '',
	`parent_ids` json NOT NULL,
	`visibility` varchar(20) NOT NULL DEFAULT 'private',
	`is_official` boolean NOT NULL DEFAULT false,
	`latest_version` int NOT NULL DEFAULT 0,
	`created_at` datetime(3) NOT NULL,
	`updated_at` datetime(3) NOT NULL,
	`deleted_at` datetime(3),
	CONSTRAINT `kits_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
ALTER TABLE `chats` ADD `kit_id` varchar(36);--> statement-breakpoint
ALTER TABLE `chats` ADD `kit_version` int;--> statement-breakpoint
ALTER TABLE `chats` ADD `stage` varchar(20) DEFAULT '' NOT NULL;--> statement-breakpoint
ALTER TABLE `messages` ADD `screen_plan_json` json;--> statement-breakpoint
ALTER TABLE `revisions` ADD `screen` varchar(120);--> statement-breakpoint
ALTER TABLE `revisions` ADD `report_json` json;--> statement-breakpoint
ALTER TABLE `revisions` ADD `rules_ok` boolean DEFAULT true NOT NULL;--> statement-breakpoint
ALTER TABLE `revisions` ADD `approved_at` datetime(3);--> statement-breakpoint
ALTER TABLE `kit_versions` ADD CONSTRAINT `kit_versions_kit_id_kits_id_fk` FOREIGN KEY (`kit_id`) REFERENCES `kits`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `kit_versions` ADD CONSTRAINT `kit_versions_created_by_users_id_fk` FOREIGN KEY (`created_by`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `kits` ADD CONSTRAINT `kits_owner_id_users_id_fk` FOREIGN KEY (`owner_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
CREATE INDEX `ix_kits_owner_id` ON `kits` (`owner_id`);--> statement-breakpoint
ALTER TABLE `chats` ADD CONSTRAINT `chats_kit_id_kits_id_fk` FOREIGN KEY (`kit_id`) REFERENCES `kits`(`id`) ON DELETE no action ON UPDATE no action;