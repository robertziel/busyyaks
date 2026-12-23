CREATE TABLE `schema_migrations`(`filename` varchar(255) NOT NULL PRIMARY KEY);
CREATE TABLE `projects`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `slug` varchar(255) NOT NULL UNIQUE,
  `path` varchar(255) NOT NULL,
  `remote` varchar(255),
  `branch` varchar(255),
  `own` boolean NOT NULL,
  `last_commit_at` integer,
  `commits_window` integer NOT NULL,
  `mine_window` integer NOT NULL,
  `dirty` integer NOT NULL,
  `unpushed` integer,
  `scanned_at` integer NOT NULL,
  `present` boolean DEFAULT(1) NOT NULL,
  `icon_path` varchar(255),
  `icon_mtime` integer,
  `pr_remote` varchar(255),
  "local_mode" varchar(255),
  "local_repo" varchar(255),
  `public_repo` varchar(255),
  `public_head` varchar(255),
  "local_error" text,
  `branches` text,
  `default_ref` varchar(255),
  `git_error` text,
  `dirty_paths` text,
  `local_base` varchar(255),
  `public_base` varchar(255),
  `branch_tips` text,
  `remote_heads` text,
  `detached_sha` varchar(255)
);
CREATE TABLE `commits`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `project_slug` varchar(255) NOT NULL,
  `sha` varchar(255) NOT NULL,
  `author` varchar(255) NOT NULL,
  `email` varchar(255) NOT NULL,
  `committed_at` integer NOT NULL,
  `subject` varchar(255) NOT NULL,
  `mine` boolean NOT NULL
);
CREATE UNIQUE INDEX `commits_project_slug_sha_index` ON `commits`(
  `project_slug`,
  `sha`
);
CREATE INDEX `commits_committed_at_index` ON `commits`(`committed_at`);
CREATE TABLE `reports`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `date` varchar(255) NOT NULL,
  `title` varchar(255) NOT NULL,
  `body_md` text NOT NULL,
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL
);
CREATE INDEX `reports_date_index` ON `reports`(`date`);
CREATE TABLE `notes`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `project_slug` varchar(255),
  `body` text NOT NULL,
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL
);
CREATE INDEX `notes_project_slug_index` ON `notes`(`project_slug`);
CREATE TABLE `scans`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `started_at` integer NOT NULL,
  `finished_at` integer,
  `repos` integer,
  `error` text
);
CREATE TABLE `daily`(
  `project_slug` varchar(255) NOT NULL,
  `day` varchar(255) NOT NULL,
  `commits` integer NOT NULL,
  `mine` integer NOT NULL,
  PRIMARY KEY(`project_slug`, `day`)
);
CREATE INDEX `daily_day_index` ON `daily`(`day`);
CREATE TABLE `cards`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `project_slug` varchar(255) NOT NULL,
  `column` varchar(255) NOT NULL,
  `position` integer NOT NULL,
  `title` varchar(255) NOT NULL,
  `notes` text DEFAULT('') NOT NULL,
  `labels` text DEFAULT('[]') NOT NULL, `assignee` varchar(255),
  `priority` varchar(255),
  `created_by` varchar(255) NOT NULL,
  `created_at` integer NOT NULL,
  `updated_at` integer NOT NULL,
  `archived_at` integer,
  `due_at` integer,
  `due_done` integer DEFAULT(0) NOT NULL,
  `cover` varchar(255),
  `owner_session` varchar(255),
  `owner_socket` varchar(255),
  `owner_missing_since` integer,
  `approved_at` integer,
  `approved_by` varchar(255),
  `qa_notes` text,
  `pr_url` varchar(255),
  `ci_url` varchar(255),
  `ui_change` boolean,
  `handoff_at` integer,
  `handoff_by` varchar(255),
  `question` text,
  `question_options` text,
  `asked_at` integer,
  `asked_by` varchar(255),
  `dialog_id` integer,
  `parent_id` integer,
  `metadata` text,
  `blocked_at` integer,
  `blocked_author` varchar(255),
  `blocked_reason` text,
  `blocked_url` text,
  `flag_reminded_at` integer,
  `review_rounds` text,
  `gate_head` varchar(255),
  `gate_state` text,
  `progress_at` integer,
  `progress_marks` text,
  `progress_pinged_at` integer,
  `progress_commented_at` integer,
  `progress_stale_at` integer,
  `progress_error` text,
  `on_hold_at` integer,
  `on_hold_by` varchar(255),
  `worker_wait_at` integer,
  `worker_wait_told_at` integer,
  `split_from` varchar(255),
  `ack_at` integer,
  `ack_by` varchar(255),
  `approve_when_green_at` integer,
  `approve_when_green_by` varchar(255),
  `approve_when_green_head` varchar(255)
);
CREATE INDEX `cards_project_slug_column_position_index` ON `cards`(
  `project_slug`,
  `column`,
  `position`
);
CREATE TABLE `card_activity`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `card_id` integer NOT NULL REFERENCES `cards` ON DELETE CASCADE,
  `kind` varchar(255) NOT NULL,
  `body` text NOT NULL,
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL,
  `edited_at` integer,
  `by_operator` boolean,
  `undelivered` boolean,
  `metrics` text
);
CREATE INDEX `card_activity_card_id_index` ON `card_activity`(`card_id`);
CREATE TABLE `board_labels`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `project_slug` varchar(255) NOT NULL,
  `name` varchar(255) NOT NULL,
  `color` varchar(255) NOT NULL,
  `created_at` integer NOT NULL
);
CREATE UNIQUE INDEX `board_labels_project_slug_name_index` ON `board_labels`(
  `project_slug`,
  `name`
);
CREATE TABLE `checklists`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `card_id` integer NOT NULL REFERENCES `cards` ON DELETE CASCADE,
  `title` varchar(255) NOT NULL,
  `position` integer NOT NULL,
  `created_at` integer NOT NULL
);
CREATE INDEX `checklists_card_id_index` ON `checklists`(`card_id`);
CREATE TABLE `checklist_items`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `checklist_id` integer NOT NULL REFERENCES `checklists` ON DELETE CASCADE,
  `body` text NOT NULL,
  `done` integer DEFAULT(0) NOT NULL,
  `position` integer NOT NULL,
  `done_by` varchar(255),
  `done_at` integer,
  `created_at` integer NOT NULL
);
CREATE INDEX `checklist_items_checklist_id_index` ON `checklist_items`(
  `checklist_id`
);
CREATE TABLE `card_pings`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `card_id` integer NOT NULL,
  `session` varchar(255) NOT NULL,
  `socket` varchar(255) NOT NULL,
  `text` text NOT NULL,
  `reason` varchar(255) NOT NULL,
  `status` varchar(255) NOT NULL,
  `attempts` integer DEFAULT(0) NOT NULL,
  `error` text,
  `created_at` integer NOT NULL,
  `done_at` integer
);
CREATE INDEX `card_pings_status_created_at_index` ON `card_pings`(
  `status`,
  `created_at`
);
CREATE TABLE `card_attachments`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `card_id` integer NOT NULL,
  `activity_id` integer,
  `filename` varchar(255) NOT NULL,
  `content_type` varchar(255) NOT NULL,
  `size` integer NOT NULL,
  `sha256` varchar(255) NOT NULL,
  `stored_path` varchar(255) NOT NULL,
  `uploaded_by` varchar(255) NOT NULL,
  `created_at` integer NOT NULL,
  `deleted_at` integer,
  `deleted_by` varchar(255)
);
CREATE INDEX `card_attachments_card_id_deleted_at_index` ON `card_attachments`(
  `card_id`,
  `deleted_at`
);
CREATE INDEX `card_attachments_activity_id_index` ON `card_attachments`(
  `activity_id`
);
CREATE TABLE `gh_users`(
  `login` varchar(255) NOT NULL PRIMARY KEY,
  `gh_id` integer,
  `name` varchar(255),
  `bio` text,
  `avatar_url` varchar(255),
  `html_url` varchar(255),
  `followers` integer,
  `public_repos` integer,
  `profile_at` integer,
  `following_synced_at` integer
);
CREATE TABLE `gh_follows`(
  `follower` varchar(255) NOT NULL,
  `followee` varchar(255) NOT NULL,
  `first_seen_at` integer NOT NULL,
  `last_seen_at` integer NOT NULL,
  `baseline` boolean NOT NULL,
  `gone_at` integer,
  PRIMARY KEY(`follower`, `followee`)
);
CREATE INDEX `gh_follows_followee_index` ON `gh_follows`(`followee`);
CREATE INDEX `gh_follows_first_seen_at_index` ON `gh_follows`(`first_seen_at`);
CREATE TABLE `gh_repos`(
  `full_name` varchar(255) NOT NULL PRIMARY KEY,
  `gh_id` integer,
  `description` text,
  `language` varchar(255),
  `stargazers_count` integer,
  `html_url` varchar(255) NOT NULL,
  `owner_avatar` varchar(255),
  `topics` text,
  `pushed_at` integer,
  `fetched_at` integer NOT NULL
);
CREATE TABLE `gh_stars`(
  `login` varchar(255) NOT NULL,
  `repo` varchar(255) NOT NULL,
  `starred_at` integer NOT NULL,
  `first_seen_at` integer NOT NULL,
  PRIMARY KEY(`login`, `repo`)
);
CREATE INDEX `gh_stars_starred_at_index` ON `gh_stars`(`starred_at`);
CREATE TABLE `gh_pages`(
  `url` varchar(255) NOT NULL PRIMARY KEY,
  `etag` varchar(255) NOT NULL,
  `items` text,
  `at` integer NOT NULL
);
CREATE TABLE `gh_runs`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `login` varchar(255) NOT NULL,
  `started_at` integer NOT NULL,
  `finished_at` integer,
  `ok` boolean,
  `error` text,
  `baseline` boolean DEFAULT(0) NOT NULL,
  `calls` integer DEFAULT(0) NOT NULL,
  `not_modified` integer DEFAULT(0) NOT NULL,
  `rate_limit` integer,
  `rate_remaining` integer,
  `rate_reset` integer,
  `followees` integer,
  `stars_added` integer,
  `follows_added` integer,
  `feed_ok` boolean,
  `feed_error` text,
  `feed_added` integer,
  `feed_calls` integer,
  `feed_not_modified` integer,
  `feed_gap` boolean
);
CREATE TABLE `session_dialogs`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `session` varchar(255) NOT NULL,
  `socket` varchar(255) NOT NULL,
  `hash` varchar(255) NOT NULL,
  `card_id` integer NOT NULL,
  `dialog` text NOT NULL,
  `posted_at` integer NOT NULL,
  `answered_at` integer,
  `answered_by` varchar(255),
  `answer` varchar(255)
);
CREATE INDEX `session_dialogs_session_hash_index` ON `session_dialogs`(
  `session`,
  `hash`
);
CREATE TABLE `gh_events`(
  `login` varchar(255) NOT NULL,
  `id` varchar(255) NOT NULL,
  `type` varchar(255) NOT NULL,
  `action` varchar(255),
  `actor` varchar(255) NOT NULL,
  `actor_avatar` varchar(255),
  `repo` varchar(255) NOT NULL,
  `public` boolean,
  `created_at` integer NOT NULL,
  `first_seen_at` integer NOT NULL,
  `digest` text NOT NULL,
  PRIMARY KEY(`login`, `id`)
);
CREATE INDEX `gh_events_login_created_at_index` ON `gh_events`(
  `login`,
  `created_at`
);
CREATE TABLE `ci_watches`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `card_id` integer NOT NULL,
  `kind` varchar(255) NOT NULL,
  `ref` integer NOT NULL,
  `pr` integer,
  `state` varchar(255),
  `pinged_at` integer,
  `commented_at` integer,
  `created_at` integer NOT NULL,
  UNIQUE(`card_id`, `kind`, `ref`)
);
CREATE TABLE `gh_pr_checks`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `repo` varchar(255) NOT NULL,
  `ref` varchar(255) NOT NULL,
  `requested_at` integer NOT NULL,
  `checked_at` integer,
  `number` integer,
  `state` varchar(255),
  `finished_at` integer,
  `error` text,
  `detail` text,
  `head` varchar(255),
  `builds` text,
  `base` varchar(255),
  `draft` boolean,
  `merge_state` varchar(255),
  `auto_merge` boolean,
  `dirty` integer,
  `base_sha` varchar(255),
  UNIQUE(`repo`, `ref`)
);
CREATE TABLE `boards`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `project_slug` varchar(255) NOT NULL UNIQUE,
  `updated_by` varchar(255) NOT NULL,
  `updated_at` integer NOT NULL,
  `created_at` integer NOT NULL,
  `archived_at` integer,
  `branch` varchar(255),
  `ci_required` text
);
CREATE TABLE `board_columns`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `project_slug` varchar(255) NOT NULL,
  `key` varchar(255) NOT NULL,
  `label` varchar(255) NOT NULL,
  `type` varchar(255) NOT NULL,
  `position` integer NOT NULL,
  `hide_after_hours` integer,
  `requires_green_ci` integer,
  UNIQUE(`project_slug`, `key`)
);
CREATE TABLE `board_transitions`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `project_slug` varchar(255) NOT NULL,
  `position` integer NOT NULL,
  `name` varchar(255) NOT NULL,
  `from_keys` text NOT NULL,
  `to_key` varchar(255) NOT NULL,
  `by` varchar(255) NOT NULL,
  `comment` integer
);
CREATE INDEX `board_transitions_project_slug_index` ON `board_transitions`(
  `project_slug`
);
CREATE TABLE `gh_merged_prs`(
  `login` varchar(255) NOT NULL,
  `repo` varchar(255) NOT NULL,
  `number` integer NOT NULL,
  `title` text NOT NULL,
  `url` varchar(255) NOT NULL,
  `merged_at` integer NOT NULL,
  `first_seen_at` integer NOT NULL,
  PRIMARY KEY(`login`, `repo`, `number`)
);
CREATE INDEX `gh_merged_prs_login_merged_at_index` ON `gh_merged_prs`(
  `login`,
  `merged_at`
);
CREATE TABLE `gh_pr_runs`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `login` varchar(255) NOT NULL,
  `since` varchar(255) NOT NULL,
  `started_at` integer NOT NULL,
  `finished_at` integer,
  `ok` boolean,
  `error` text,
  `found` integer,
  `added` integer,
  `calls` integer
);
CREATE INDEX `gh_pr_runs_login_id_index` ON `gh_pr_runs`(`login`, `id`);
CREATE TABLE `agent_seen`(
  `key` varchar(255) NOT NULL PRIMARY KEY,
  `seen_at` double precision NOT NULL
);
CREATE TABLE `gh_pr_states`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `repo` varchar(255) NOT NULL,
  `ref` varchar(255) NOT NULL,
  `requested_at` integer NOT NULL,
  `checked_at` integer,
  `number` integer,
  `url` varchar(255),
  `state` varchar(255),
  `error` text,
  `closed_at` integer,
  `reason` varchar(255),
  `base` varchar(255),
  `merge_state` varchar(255),
  `auto_merge` boolean,
  `dirty` integer,
  `head` varchar(255),
  `title` text,
  UNIQUE(`repo`, `ref`)
);
CREATE TABLE `agent_settings`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `doc` text NOT NULL,
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL
);
CREATE TABLE `daily_report_settings`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `doc` text NOT NULL,
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL
);
CREATE TABLE `setup_completions`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL
);
CREATE TABLE `agent_sessions`(
  `id` INTEGER DEFAULT(NULL) NOT NULL PRIMARY KEY AUTOINCREMENT,
  `session` varchar(255) DEFAULT(NULL) NOT NULL,
  `socket` varchar(255) DEFAULT(NULL) NOT NULL,
  `project_slug` varchar(255) DEFAULT(NULL) NOT NULL,
  `type_key` varchar(255) DEFAULT(NULL) NOT NULL,
  `launcher_key` varchar(255) DEFAULT(NULL) NOT NULL,
  `agent_name` varchar(255) DEFAULT(NULL) NOT NULL,
  `launched_by` varchar(255) DEFAULT(NULL) NOT NULL,
  `launched_at` INTEGER DEFAULT(NULL) NOT NULL,
  `last_seen_at` INTEGER DEFAULT(NULL) NULL,
  `ended_at` INTEGER DEFAULT(NULL) NULL,
  `end_reason` TEXT DEFAULT(NULL) NULL,
  `lead_id` INTEGER DEFAULT(NULL) NULL,
  `needs_lead` INTEGER DEFAULT(0) NOT NULL,
  `lead_key_digest` varchar(255) DEFAULT(NULL) NULL,
  CONSTRAINT `agent_sessions_lead_required` CHECK(needs_lead = 0 OR lead_id IS NOT NULL)
);
CREATE INDEX `agent_sessions_project_slug_ended_at_index` ON `agent_sessions`(
  `project_slug`,
  `ended_at`
);
CREATE INDEX `agent_sessions_session_ended_at_index` ON `agent_sessions`(
  `session`,
  `ended_at`
);
CREATE TABLE `gh_pollers`(
  `name` varchar(255) NOT NULL PRIMARY KEY,
  `ran_at` integer NOT NULL,
  `calls` integer NOT NULL,
  `not_modified` integer NOT NULL,
  `rate_limit` integer,
  `rate_remaining` integer,
  `rate_reset` integer,
  `paused_until` integer,
  `error` text
);
CREATE TABLE `workflow_files`(
  `project_slug` varchar(255) NOT NULL PRIMARY KEY,
  `path` text NOT NULL,
  `applied_sha` varchar(255),
  `applied_at` integer,
  `error` text,
  `error_at` integer,
  `checked_at` integer NOT NULL
);
CREATE TABLE `runtime_settings`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `doc` text NOT NULL,
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL
);
CREATE TABLE `git_host_connections`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `provider` varchar(255),
  `login` varchar(255),
  `token_hint` varchar(255),
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL,
  `base_url` varchar(255)
);
CREATE TABLE `dictation_settings`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `doc` text NOT NULL,
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL
);
CREATE TABLE `session_roles`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `session` varchar(255) NOT NULL UNIQUE,
  `project_slug` varchar(255) NOT NULL,
  `type_key` varchar(255) NOT NULL,
  `role` varchar(255),
  `created_at` integer NOT NULL
);
CREATE TABLE `project_models`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `project_slug` varchar(255) NOT NULL,
  `doc` text NOT NULL,
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL
);
CREATE INDEX `project_models_project_slug_index` ON `project_models`(
  `project_slug`
);
CREATE TABLE `appearance_settings`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `doc` text NOT NULL,
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL
);
CREATE TABLE `layout_settings`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `doc` text NOT NULL,
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL
);
CREATE TABLE `terminal_settings`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `doc` text NOT NULL,
  `author` varchar(255) NOT NULL,
  `created_at` integer NOT NULL
);
CREATE TABLE `github_bot_requests`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `delivery` varchar(255) NOT NULL UNIQUE,
  `bot` varchar(255) NOT NULL,
  `repo` varchar(255) NOT NULL,
  `number` integer NOT NULL,
  `actor` varchar(255) NOT NULL,
  `project_slug` varchar(255) NOT NULL,
  `card_id` integer NOT NULL,
  `created_at` integer NOT NULL
);
CREATE INDEX `github_bot_requests_bot_repo_number_index` ON `github_bot_requests`(
  `bot`,
  `repo`,
  `number`
);
CREATE UNIQUE INDEX `github_bot_requests_one_coder_card` ON `github_bot_requests`(
  `repo`,
  `number`
) WHERE(
  `bot` = 'coder'
);
CREATE TABLE `mcp_calls`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `at` integer NOT NULL,
  `scope` varchar(255) NOT NULL,
  `actor` varchar(255),
  `method` varchar(255) NOT NULL,
  `tool` varchar(255),
  `card_id` integer,
  `project` varchar(255),
  `outcome` varchar(255) NOT NULL,
  `error` varchar(255),
  `duration_ms` integer
);
CREATE INDEX `mcp_calls_at_index` ON `mcp_calls`(`at`);
CREATE INDEX `mcp_calls_tool_at_index` ON `mcp_calls`(`tool`, `at`);
CREATE INDEX `mcp_calls_card_id_index` ON `mcp_calls`(`card_id`);
CREATE TABLE `agent_usage`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `session_id` varchar(255) NOT NULL,
  `agent_id` varchar(255) DEFAULT('') NOT NULL,
  `model` varchar(255) NOT NULL,
  `at` integer NOT NULL,
  `last_at` integer NOT NULL,
  `role` varchar(255),
  `session` varchar(255),
  `socket` varchar(255),
  `project_slug` varchar(255),
  `type_key` varchar(255),
  `card_id` integer,
  `column_label` varchar(255),
  `input_tokens` integer,
  `output_tokens` integer,
  `cache_read_tokens` integer,
  `cache_write_tokens` integer,
  `messages` integer,
  `tool_calls` integer
);
CREATE UNIQUE INDEX `agent_usage_session_id_agent_id_model_at_index` ON `agent_usage`(
  `session_id`,
  `agent_id`,
  `model`,
  `at`
);
CREATE INDEX `agent_usage_at_index` ON `agent_usage`(`at`);
CREATE INDEX `agent_usage_card_id_index` ON `agent_usage`(`card_id`);
CREATE TABLE `agent_usage_reads`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `last_at` integer NOT NULL,
  `ok_at` integer,
  `generated_at` integer,
  `error` varchar(255)
);
INSERT INTO schema_migrations (filename) VALUES
('20261101000000_create_core.rb'),
('20261101230000_create_daily.rb'),
('20261102000000_create_kanban.rb'),
('20261102120000_add_project_icons.rb'),
('20261103000000_kanban_trello.rb'),
('20261104000000_kanban_owner_sessions.rb'),
('20261105000000_card_attachments.rb'),
('20261106000000_card_approval.rb'),
('20261107000000_card_handoff.rb'),
('20261108000000_github_network.rb'),
('20261109000000_card_question.rb'),
('20261110000000_session_dialogs.rb'),
('20261111000000_github_feed.rb'),
('20261112000000_agents_kanban_schema.rb'),
('20261113000000_agent_sessions.rb'),
('20261114000000_agents_kanban_ci_watches.rb'),
('20261114000001_gh_pr_checks.rb'),
('20261115000000_agents_kanban_workflows.rb'),
('20261116000000_agents_kanban_boards.rb'),
('20261117000000_projects_pr_remote.rb'),
('20261118000000_gh_merged_prs.rb'),
('20261119000000_agent_seen.rb'),
('20261120000000_agents_kanban_hide_after_hours.rb'),
('20261121000000_pr_flags.rb'),
('20261122000000_agents_kanban_workflow_v3.rb'),
('20261123000000_gh_pr_checks_detail.rb'),
('20261124000000_agents_kanban_board_positions.rb'),
('20261125000000_agents_kanban_gate_head.rb'),
('20261127000000_projects_git_read.rb'),
('20261130000000_local_naming.rb'),
('20261201000000_projects_dirty_paths.rb'),
('20261202000000_agent_settings.rb'),
('20261203000000_cards_assigned_prs.rb'),
('20261204000000_daily_report_settings.rb'),
('20261205000000_setup_completions.rb'),
('20261206000000_agents_kanban_session_boards.rb'),
('20261207463000_lead_first_boards.rb'),
('20261207470000_gh_pr_checks_builds.rb'),
('20261208000000_gh_pollers.rb'),
('20261208046700_pr_closed_reason.rb'),
('20261208468000_pr_base_merge_flags.rb'),
('20261208472000_gh_hook_dirty.rb'),
('20261208497000_pr_checks_base_sha.rb'),
('20261209429000_workflow_files.rb'),
('20261209492000_progress_watch.rb'),
('20261210469000_agents_kanban_pr_lists.rb'),
('20261217523000_runtime_settings.rb'),
('20261219429000_runtime_writer_sync.rb'),
('20261221574000_agents_kanban_on_hold.rb'),
('20261221584000_gate_requires_green_ci.rb'),
('20261224281000_projects_detached_sha.rb'),
('20261224600000_busyyaks_session_prefix.rb'),
('20261225000000_team_lead_label.rb'),
('20261225100000_launch_bar_keys.rb'),
('20261225612000_lead_never_assignee.rb'),
('20261225613000_comment_actions.rb'),
('20261226610000_parked_exits_operator_only.rb'),
('20261227630000_git_host_connections.rb'),
('20261228634000_dictation_settings.rb'),
('20261229667000_session_roles.rb'),
('20261229675000_gh_pr_states_head.rb'),
('20261230735000_gh_pr_states_title.rb'),
('20261230744000_agent_models.rb'),
('20261230744001_comment_metrics.rb'),
('20261231752000_appearance_settings.rb'),
('20261231752100_layout_settings.rb'),
('20261231752200_daily_report_context_from_gateway.rb'),
('20261231763000_appearance_aurora_default.rb'),
('20261231777000_terminal_settings.rb'),
('20261231798000_github_bot_requests.rb'),
('20261231815000_implement_subagent.rb'),
('20261231822000_git_host_base_url.rb'),
('20261231823000_mcp_calls.rb'),
('20261231830000_sub_boards.rb'),
('20261231907000_acknowledge_wait.rb'),
('20261231908000_agents_kanban_ci_required.rb'),
('20261231929000_agent_usage.rb'),
('20261231937000_approve_when_green.rb'),
('20261232063000_appearance_density.rb');
