# frozen_string_literal: true

ENV["HANAMI_ENV"] ||= "test"
require "hanami/prepare"
require "minitest/autorun"
require "minitest/mock" # Object#stub: minitest 6 ships it in the minitest-mock gem
require "busyyaks/store"
require_relative "support/sign_in"
require_relative "support/hanami_app"
require_relative "support/refusal"
require_relative "support/env"
require_relative "support/json_api"
require_relative "support/ci_board"
require_relative "support/agent_usage_case"
require_relative "support/mcp_server_case"

# config/busyyaks.yml `launch` for a test Config: no trusted paths, the one plain-claude invocation
LAUNCH_CLAUDE = {
  "trusted_paths" => [], "commands" => [{ "kind" => "claude_code", "command" => "claude", "args" => [], "via_shell" => false }],
  "start_seconds" => 30, "tmux" => "tmux", "scopes" => nil, "sandbox" => nil,
}.freeze
# config/busyyaks.yml `terminal` for a test Config: not through PUBLIC_HOST, 4 open at once
TERMINAL_DENY = { "public_host" => "deny", "max_open" => 4 }.freeze
# config/busyyaks.yml `ci` for a test Config (card #470): o/r's jenkins/ci gates, pending over 60 min = stuck
SKILLS_SETTINGS = { "max_bytes" => 65_536, "max_start_bytes" => 32_768, "project" => "allow", "local_dir" => nil }.freeze
UPDATES_SETTINGS = { "remote" => "origin", "branch" => "main", "tags" => "v*", "channel" => "tags",
                     "check_minutes" => 60, }.freeze
MCP_CALLS_SETTINGS = { "retention_days" => 30 }.freeze
USAGE_SETTINGS = { "retention_days" => 30 }.freeze
CI_SETTINGS = { "max_pending_minutes" => 60 }.freeze

# The agent settings the suite runs on (test/fixtures/agents.yml: two launchers) as the newest revision — written once
# here and again before every DBReset test (a test may save revisions of its own).
module AgentSettingsFixture
  DOC = YAML.safe_load_file(File.expand_path("fixtures/agents.yml", __dir__))

  def self.install!(db = Hanami.app["db.gateway"].connection)
    db[:agent_settings].delete
    db[:agent_settings].insert(doc: JSON.generate(DOC), author: "test fixture", created_at: 0)
  end
end
AgentSettingsFixture.install!

# {subagent role → model} a session on the fixture's fullclaude harness is told: what bin/launcher stages
SUBAGENT_MODELS = Busyyaks::AgentModels.global(AgentSettingsFixture::DOC)["subagents"].transform_values { _1["fullclaude"] }

# The git host the suite runs on: GitHub connected as LOGIN, before
# every DBReset test. A test of the "not connected" state calls none! first.
module GitHostFixture
  LOGIN = "octotest"

  def self.install!(db = Hanami.app["db.gateway"].connection)
    db[:git_host_connections].delete
    db[:git_host_connections].insert(provider: "github", login: LOGIN, token_hint: "…test", author: "test fixture",
                                     created_at: 0)
  end

  def self.none!(db = Hanami.app["db.gateway"].connection) = db[:git_host_connections].delete
end

module DBReset
  def setup
    super
    db = Hanami.app["db.gateway"].connection
    AgentSettingsFixture.install!(db)
    GitHostFixture.install!(db)
    %i[daily_report_settings agent_sessions session_dialogs card_attachments card_pings checklist_items checklists
       board_labels card_activity cards projects commits reports notes scans daily gh_users gh_follows gh_repos gh_stars
       gh_pages gh_runs gh_events gh_pr_checks gh_pr_states ci_watches gh_merged_prs gh_pr_runs
       setup_completions gh_pollers workflow_files dictation_settings session_roles project_models
       terminal_settings github_bot_requests mcp_calls agent_usage agent_usage_reads].each { |t| db[t].delete }
    # the projects' boards go; the TEMPLATE board (project_slug "", seeded by the migration) stays — every project is
    # instantiated from it
    %i[board_transitions board_columns boards].each { |t| db[t].exclude(project_slug: "").delete }
    # the services' timing: back to the migration's revision (config/runtime.template.yml), the one every test reads
    db[:runtime_settings].exclude(id: db[:runtime_settings].min(:id)).delete
    # the Appearance: back to the migrations' revisions (the dark seed, Aurora — the default, card #763 — and its
    # successor with density: comfortable)
    db[:appearance_settings].exclude(author: ["migration 20261231752000", "migration 20261231763000",
                                              "migration 20261232063000",]).delete
    # the page layouts: back to the migration's revision (every page's default)
    db[:layout_settings].exclude(id: db[:layout_settings].min(:id)).delete
  end

  def store = Busyyaks::Store.default
end
