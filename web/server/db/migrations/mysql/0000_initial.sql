CREATE TABLE `app_settings` (
	`key` varchar(60) NOT NULL,
	`value_json` json,
	`updated_by` varchar(36),
	`updated_at` datetime(3) NOT NULL,
	CONSTRAINT `app_settings_key` PRIMARY KEY(`key`)
);
--> statement-breakpoint
CREATE TABLE `attachments` (
	`id` varchar(36) NOT NULL,
	`message_id` varchar(36),
	`user_id` varchar(36) NOT NULL,
	`file_name` varchar(255) NOT NULL,
	`mime` varchar(120) NOT NULL DEFAULT 'application/octet-stream',
	`size_bytes` int NOT NULL DEFAULT 0,
	`storage_path` varchar(500) NOT NULL DEFAULT '',
	`text_excerpt` mediumtext NOT NULL,
	`created_at` datetime(3) NOT NULL,
	CONSTRAINT `attachments_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `audit_logs` (
	`id` varchar(36) NOT NULL,
	`actor_id` varchar(36),
	`action` varchar(60) NOT NULL,
	`target_type` varchar(40) NOT NULL DEFAULT '',
	`target_id` varchar(36) NOT NULL DEFAULT '',
	`before_json` json,
	`after_json` json,
	`ip` varchar(64) NOT NULL DEFAULT '',
	`created_at` datetime(3) NOT NULL,
	CONSTRAINT `audit_logs_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `chat_shares` (
	`id` varchar(36) NOT NULL,
	`chat_id` varchar(36) NOT NULL,
	`user_id` varchar(36) NOT NULL,
	`permission` varchar(20) NOT NULL DEFAULT 'view',
	`created_by` varchar(36) NOT NULL,
	`created_at` datetime(3) NOT NULL,
	`revoked_at` datetime(3),
	CONSTRAINT `chat_shares_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `chats` (
	`id` varchar(36) NOT NULL,
	`user_id` varchar(36) NOT NULL,
	`project_id` varchar(36),
	`style_id` varchar(36),
	`title` varchar(200) NOT NULL,
	`input_kind` varchar(20) NOT NULL DEFAULT 'text',
	`archived` boolean NOT NULL DEFAULT false,
	`created_at` datetime(3) NOT NULL,
	`updated_at` datetime(3) NOT NULL,
	`deleted_at` datetime(3),
	CONSTRAINT `chats_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `comments` (
	`id` varchar(36) NOT NULL,
	`chat_id` varchar(36) NOT NULL,
	`revision` varchar(4),
	`parent_id` varchar(36),
	`author_id` varchar(36) NOT NULL,
	`body` text NOT NULL,
	`x` double,
	`y` double,
	`resolved_at` datetime(3),
	`resolved_by` varchar(36),
	`created_at` datetime(3) NOT NULL,
	`deleted_at` datetime(3),
	CONSTRAINT `comments_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `design_profiles` (
	`project_id` varchar(36) NOT NULL,
	`profile_json` json NOT NULL,
	`scanned_files` int NOT NULL DEFAULT 0,
	`updated_at` datetime(3) NOT NULL,
	CONSTRAINT `design_profiles_project_id` PRIMARY KEY(`project_id`)
);
--> statement-breakpoint
CREATE TABLE `email_outbox` (
	`id` varchar(36) NOT NULL,
	`to_email` varchar(254) NOT NULL,
	`template` varchar(60) NOT NULL,
	`payload_json` json NOT NULL,
	`status` varchar(20) NOT NULL DEFAULT 'queued',
	`attempts` int NOT NULL DEFAULT 0,
	`sent_at` datetime(3),
	`created_at` datetime(3) NOT NULL,
	CONSTRAINT `email_outbox_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `llm_providers` (
	`id` varchar(36) NOT NULL,
	`name` varchar(120) NOT NULL,
	`kind` varchar(40) NOT NULL,
	`base_url` varchar(500) NOT NULL,
	`model` varchar(200) NOT NULL,
	`api_key_encrypted` text NOT NULL,
	`settings_json` json NOT NULL,
	`is_active` boolean NOT NULL DEFAULT false,
	`created_by` varchar(36),
	`updated_at` datetime(3) NOT NULL,
	CONSTRAINT `llm_providers_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `login_events` (
	`id` varchar(36) NOT NULL,
	`user_id` varchar(36),
	`email_tried` varchar(254) NOT NULL,
	`success` boolean NOT NULL,
	`reason` varchar(120) NOT NULL DEFAULT '',
	`ip` varchar(64) NOT NULL DEFAULT '',
	`user_agent` varchar(255) NOT NULL DEFAULT '',
	`created_at` datetime(3) NOT NULL,
	CONSTRAINT `login_events_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `messages` (
	`id` varchar(36) NOT NULL,
	`chat_id` varchar(36) NOT NULL,
	`sender` varchar(10) NOT NULL,
	`text` mediumtext NOT NULL,
	`revision_id` varchar(36),
	`error` text NOT NULL,
	`plan_json` json,
	`created_at` datetime(3) NOT NULL,
	CONSTRAINT `messages_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `password_resets` (
	`id` varchar(36) NOT NULL,
	`user_id` varchar(36) NOT NULL,
	`token_hash` varchar(64) NOT NULL,
	`expires_at` datetime(3) NOT NULL,
	`used_at` datetime(3),
	CONSTRAINT `password_resets_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `projects` (
	`id` varchar(36) NOT NULL,
	`owner_id` varchar(36) NOT NULL,
	`name` varchar(200) NOT NULL,
	`state_management` varchar(60) NOT NULL DEFAULT '',
	`widget_count` int NOT NULL DEFAULT 0,
	`created_at` datetime(3) NOT NULL,
	`deleted_at` datetime(3),
	CONSTRAINT `projects_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `refresh_tokens` (
	`id` varchar(36) NOT NULL,
	`user_id` varchar(36) NOT NULL,
	`token_hash` varchar(64) NOT NULL,
	`expires_at` datetime(3) NOT NULL,
	`revoked_at` datetime(3),
	`user_agent` varchar(255) NOT NULL DEFAULT '',
	`ip` varchar(64) NOT NULL DEFAULT '',
	`created_at` datetime(3) NOT NULL,
	CONSTRAINT `refresh_tokens_id` PRIMARY KEY(`id`),
	CONSTRAINT `refresh_tokens_token_hash_unique` UNIQUE(`token_hash`)
);
--> statement-breakpoint
CREATE TABLE `revisions` (
	`id` varchar(36) NOT NULL,
	`chat_id` varchar(36) NOT NULL,
	`label` varchar(4) NOT NULL,
	`note` varchar(255) NOT NULL DEFAULT '',
	`html` longtext NOT NULL,
	`file_path` varchar(500) NOT NULL DEFAULT '',
	`sha256` varchar(64) NOT NULL DEFAULT '',
	`size_bytes` int NOT NULL DEFAULT 0,
	`model` varchar(120) NOT NULL DEFAULT '',
	`seconds` double NOT NULL DEFAULT 0,
	`is_alternative` boolean NOT NULL DEFAULT false,
	`created_by` varchar(36) NOT NULL,
	`created_at` datetime(3) NOT NULL,
	CONSTRAINT `revisions_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `styles` (
	`id` varchar(36) NOT NULL,
	`owner_id` varchar(36) NOT NULL,
	`name` varchar(120) NOT NULL,
	`description` text NOT NULL,
	`source_project_id` varchar(36),
	`profile_json` json NOT NULL,
	`version` int NOT NULL DEFAULT 1,
	`visibility` varchar(20) NOT NULL DEFAULT 'private',
	`is_official` boolean NOT NULL DEFAULT false,
	`created_at` datetime(3) NOT NULL,
	`updated_at` datetime(3) NOT NULL,
	`deleted_at` datetime(3),
	CONSTRAINT `styles_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `usage_events` (
	`id` varchar(36) NOT NULL,
	`user_id` varchar(36) NOT NULL,
	`chat_id` varchar(36),
	`provider_id` varchar(36),
	`model` varchar(120) NOT NULL DEFAULT '',
	`kind` varchar(20) NOT NULL,
	`success` boolean NOT NULL,
	`error` text NOT NULL,
	`prompt_tokens` int NOT NULL DEFAULT 0,
	`completion_tokens` int NOT NULL DEFAULT 0,
	`seconds` double NOT NULL DEFAULT 0,
	`created_at` datetime(3) NOT NULL,
	CONSTRAINT `usage_events_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `usage_plans` (
	`id` varchar(36) NOT NULL,
	`name` varchar(60) NOT NULL,
	`monthly_generations` int NOT NULL,
	`daily_generations` int NOT NULL,
	`max_upload_mb` int NOT NULL,
	`is_default` boolean NOT NULL DEFAULT false,
	CONSTRAINT `usage_plans_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `usage_topups` (
	`id` varchar(36) NOT NULL,
	`user_id` varchar(36) NOT NULL,
	`month` varchar(7) NOT NULL,
	`extra_generations` int NOT NULL,
	`reason` varchar(255) NOT NULL DEFAULT '',
	`granted_by` varchar(36),
	`created_at` datetime(3) NOT NULL,
	CONSTRAINT `usage_topups_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `user_limits` (
	`user_id` varchar(36) NOT NULL,
	`plan_id` varchar(36),
	`monthly_override` int,
	`daily_override` int,
	`allowed_provider_ids` json,
	`updated_by` varchar(36),
	`updated_at` datetime(3) NOT NULL,
	`day_reset_at` datetime(3),
	CONSTRAINT `user_limits_user_id` PRIMARY KEY(`user_id`)
);
--> statement-breakpoint
CREATE TABLE `users` (
	`id` varchar(36) NOT NULL,
	`email` varchar(254) NOT NULL,
	`name` varchar(120) NOT NULL,
	`password_hash` varchar(255) NOT NULL,
	`role` varchar(20) NOT NULL DEFAULT 'user',
	`status` varchar(20) NOT NULL DEFAULT 'pending',
	`department` varchar(120) NOT NULL DEFAULT '',
	`reason` text NOT NULL,
	`must_change_password` boolean NOT NULL DEFAULT false,
	`failed_logins` int NOT NULL DEFAULT 0,
	`locked_until` datetime(3),
	`approved_by` varchar(36),
	`approved_at` datetime(3),
	`last_login_at` datetime(3),
	`last_active_at` datetime(3),
	`created_at` datetime(3) NOT NULL,
	`deleted_at` datetime(3),
	CONSTRAINT `users_id` PRIMARY KEY(`id`),
	CONSTRAINT `users_email_unique` UNIQUE(`email`)
);
--> statement-breakpoint
ALTER TABLE `app_settings` ADD CONSTRAINT `app_settings_updated_by_users_id_fk` FOREIGN KEY (`updated_by`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `attachments` ADD CONSTRAINT `attachments_message_id_messages_id_fk` FOREIGN KEY (`message_id`) REFERENCES `messages`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `attachments` ADD CONSTRAINT `attachments_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `audit_logs` ADD CONSTRAINT `audit_logs_actor_id_users_id_fk` FOREIGN KEY (`actor_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `chat_shares` ADD CONSTRAINT `chat_shares_chat_id_chats_id_fk` FOREIGN KEY (`chat_id`) REFERENCES `chats`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `chat_shares` ADD CONSTRAINT `chat_shares_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `chat_shares` ADD CONSTRAINT `chat_shares_created_by_users_id_fk` FOREIGN KEY (`created_by`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `chats` ADD CONSTRAINT `chats_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `chats` ADD CONSTRAINT `chats_project_id_projects_id_fk` FOREIGN KEY (`project_id`) REFERENCES `projects`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `chats` ADD CONSTRAINT `chats_style_id_styles_id_fk` FOREIGN KEY (`style_id`) REFERENCES `styles`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `comments` ADD CONSTRAINT `comments_chat_id_chats_id_fk` FOREIGN KEY (`chat_id`) REFERENCES `chats`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `comments` ADD CONSTRAINT `comments_parent_id_comments_id_fk` FOREIGN KEY (`parent_id`) REFERENCES `comments`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `comments` ADD CONSTRAINT `comments_author_id_users_id_fk` FOREIGN KEY (`author_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `comments` ADD CONSTRAINT `comments_resolved_by_users_id_fk` FOREIGN KEY (`resolved_by`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `design_profiles` ADD CONSTRAINT `design_profiles_project_id_projects_id_fk` FOREIGN KEY (`project_id`) REFERENCES `projects`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `llm_providers` ADD CONSTRAINT `llm_providers_created_by_users_id_fk` FOREIGN KEY (`created_by`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `login_events` ADD CONSTRAINT `login_events_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `messages` ADD CONSTRAINT `messages_chat_id_chats_id_fk` FOREIGN KEY (`chat_id`) REFERENCES `chats`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `password_resets` ADD CONSTRAINT `password_resets_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `projects` ADD CONSTRAINT `projects_owner_id_users_id_fk` FOREIGN KEY (`owner_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `refresh_tokens` ADD CONSTRAINT `refresh_tokens_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `revisions` ADD CONSTRAINT `revisions_chat_id_chats_id_fk` FOREIGN KEY (`chat_id`) REFERENCES `chats`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `revisions` ADD CONSTRAINT `revisions_created_by_users_id_fk` FOREIGN KEY (`created_by`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `styles` ADD CONSTRAINT `styles_owner_id_users_id_fk` FOREIGN KEY (`owner_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `styles` ADD CONSTRAINT `styles_source_project_id_projects_id_fk` FOREIGN KEY (`source_project_id`) REFERENCES `projects`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `usage_events` ADD CONSTRAINT `usage_events_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `usage_topups` ADD CONSTRAINT `usage_topups_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `usage_topups` ADD CONSTRAINT `usage_topups_granted_by_users_id_fk` FOREIGN KEY (`granted_by`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `user_limits` ADD CONSTRAINT `user_limits_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `user_limits` ADD CONSTRAINT `user_limits_plan_id_usage_plans_id_fk` FOREIGN KEY (`plan_id`) REFERENCES `usage_plans`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `user_limits` ADD CONSTRAINT `user_limits_updated_by_users_id_fk` FOREIGN KEY (`updated_by`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `users` ADD CONSTRAINT `users_approved_by_users_id_fk` FOREIGN KEY (`approved_by`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
CREATE INDEX `ix_attachments_message_id` ON `attachments` (`message_id`);--> statement-breakpoint
CREATE INDEX `ix_attachments_user_id` ON `attachments` (`user_id`);--> statement-breakpoint
CREATE INDEX `ix_audit_logs_actor_id` ON `audit_logs` (`actor_id`);--> statement-breakpoint
CREATE INDEX `ix_audit_logs_action` ON `audit_logs` (`action`);--> statement-breakpoint
CREATE INDEX `ix_audit_logs_created_at` ON `audit_logs` (`created_at`);--> statement-breakpoint
CREATE INDEX `ix_chat_shares_chat_id` ON `chat_shares` (`chat_id`);--> statement-breakpoint
CREATE INDEX `ix_chat_shares_user` ON `chat_shares` (`user_id`,`revoked_at`);--> statement-breakpoint
CREATE INDEX `ix_chats_user_updated` ON `chats` (`user_id`,`updated_at`);--> statement-breakpoint
CREATE INDEX `ix_chats_style_id` ON `chats` (`style_id`);--> statement-breakpoint
CREATE INDEX `ix_comments_chat_time` ON `comments` (`chat_id`,`created_at`);--> statement-breakpoint
CREATE INDEX `ix_login_events_user_id` ON `login_events` (`user_id`);--> statement-breakpoint
CREATE INDEX `ix_messages_chat_time` ON `messages` (`chat_id`,`created_at`);--> statement-breakpoint
CREATE INDEX `ix_projects_owner_id` ON `projects` (`owner_id`);--> statement-breakpoint
CREATE INDEX `ix_refresh_tokens_user_id` ON `refresh_tokens` (`user_id`);--> statement-breakpoint
CREATE INDEX `ix_revisions_chat_id` ON `revisions` (`chat_id`);--> statement-breakpoint
CREATE INDEX `ix_styles_owner_id` ON `styles` (`owner_id`);--> statement-breakpoint
CREATE INDEX `ix_usage_user_time` ON `usage_events` (`user_id`,`created_at`);--> statement-breakpoint
CREATE INDEX `ix_usage_topups_user_id` ON `usage_topups` (`user_id`);--> statement-breakpoint
CREATE INDEX `ix_users_status` ON `users` (`status`);