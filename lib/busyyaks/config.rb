# frozen_string_literal: true

require "yaml"
require_relative "engines"
require_relative "agent_collector"
require_relative "daily_report_settings"
require_relative "owner_remotes"
require_relative "launch_trust"
require_relative "launcher_rules"
require_relative "sandbox"
require_relative "agent_settings"
require_relative "terminal"
require_relative "github_hook"
require_relative "github_bots"
require_relative "ci_settings"
require_relative "skills"
require_relative "updates"
require_relative "mcp_call_log"
require_relative "agent_usage"

module Busyyaks
  # The deployment's YAML (config/busyyaks.yml). Every key required, unknown keys refused,
  # no defaults: a missing value fails at boot, not as a quietly empty dashboard.
  class Config
    class Invalid < StandardError; end

    KEYS = %w[roots search_depth owner_remotes author_emails window_days reap_protect auth agents launch
              terminal github_hook github_bots ci skills updates mcp_calls usage].freeze
    OPTIONAL = %w[engines daily_report_runners].freeze
    attr_reader :roots, :search_depth, :owner_remotes, :author_emails, :window_days, :reap_protect, :engines,
                :daily_report_runners, :auth, :agent_collector, :trusted_paths, :launch_commands,
                :launch_start_seconds, :launch_tmux, :launch_scopes, :launch_sandbox, :terminal, :github_hook, :ci, :skills,
                :updates, :github_bots, :mcp_calls_retention_days, :usage_retention_days

    # mount: where compose mounts PROJECTS_ROOT (.env PROJECTS_MOUNT, the one place it is set): every root is under it.
    def self.load(path = ENV.fetch("BUSYYAKS_CONFIG"), mount: ENV.fetch("PROJECTS_MOUNT"))
      raise Invalid, "config file not found: #{path}" unless File.file?(path)

      new(YAML.safe_load_file(path)).tap do |c|
        c.roots_under!(mount)
        LaunchTrust.under_mount!(c.trusted_paths, mount)
      rescue LaunchTrust::Invalid => e
        raise Invalid, e.message
      end
    end

    def bots_need!
      return if @github_bots.nil?
      raise Invalid, "github_bots needs github_hook (the bots' requests arrive as webhooks)" if @github_hook.nil?
      raise Invalid, "github_bots needs launch.sandbox (a bot's token goes into a coi box only)" if @launch_sandbox.nil?
    end

    def roots_under!(mount)
      outside = roots.map { |r| r[:path] }.reject { |p| p == mount || p.start_with?("#{mount.chomp('/')}/") }
      return if outside.empty?

      raise Invalid, "roots #{outside.join(', ')} not under PROJECTS_MOUNT #{mount} (where compose mounts PROJECTS_ROOT)"
    end

    def initialize(hash)
      raise Invalid, "config must be a mapping" unless hash.is_a?(Hash)

      moved!(hash)
      keys!(hash)
      @roots = parse_roots(hash["roots"])
      read_launch(hash)
      read_scan(hash)
      read_auth(hash)
      read_parts(hash)
    end

    private

    # a part's own validator: its refusal is this config's
    def part(error)
      yield
    rescue error => e
      raise Invalid, e.message
    end

    # blocks that live in the database now
    def moved!(hash)
      if hash.key?("daily_report")
        raise Invalid, "daily_report moved to the database: Settings → Daily report edits it. Move it: " \
                       "1. copy the daily_report block into a file; 2. replace it here by daily_report_runners: " \
                       "[{type, command, home}] (its runner's); 3. `bin/daily-report-settings import < file` " \
                       "(docs/DAILY-REPORT.md § Moving off config/busyyaks.yml)"
      end
      if hash.key?("dictation")
        raise Invalid, "dictation moved to the database: Settings → Dictation edits it. Move it: " \
                       "type it on that page, or 1. copy the dictation block into a file and add url + token " \
                       "(the old .env DICTATION_URL / DICTATION_TOKEN); 2. delete it here; 3. restart web; " \
                       "4. `bin/dictation-settings import < file` (docs/DEPLOY.md § Dictation)"
      end
    end

    def keys!(hash)
      unknown = hash.keys - KEYS - OPTIONAL
      missing = KEYS - hash.keys
      raise Invalid, "unknown keys: #{unknown.join(', ')}" if unknown.any?
      raise Invalid, "missing keys: #{missing.join(', ')}" if missing.any?
    end

    def read_launch(hash)
      # launch.trusted_paths: whose folder-trust prompt bin/launcher answers (LaunchTrust; [] = none)
      @trusted_paths = part(LaunchTrust::Invalid) { LaunchTrust.parse!(hash["launch"]) }
      # launch.commands: the command names any launcher may run on this host (AgentSettings)
      @launch_commands = part(AgentSettings::Error) { AgentSettings.commands!(hash["launch"]["commands"]) }
      # launch.start_seconds: how long bin/launcher waits for a started claude to come up (LauncherRules)
      @launch_start_seconds = part(LauncherRules::Invalid) { LauncherRules.start_seconds!(hash["launch"]["start_seconds"]) }
      # launch.tmux: the tmux program the launcher and the collector run (LauncherRules)
      @launch_tmux = part(LauncherRules::Invalid) { LauncherRules.tmux!(hash["launch"]["tmux"]) }
      # launch.scopes: each session in its own systemd user scope, the lead oomd's last pick (LauncherRules)
      raise Invalid, "launch.scopes is required (null = no systemd user manager on this host)" \
        unless hash["launch"].key?("scopes")

      @launch_scopes = part(LauncherRules::Invalid) { LauncherRules.scopes!(hash["launch"]["scopes"]) }
      # launch.sandbox: where a session runs — the host, or its own coi system container (Sandbox)
      raise Invalid, "launch.sandbox is required (null = sessions run on the host)" unless hash["launch"].key?("sandbox")

      @launch_sandbox = part(Sandbox::Invalid) { Sandbox.parse!(hash["launch"]["sandbox"]) }
    end

    def read_scan(hash)
      @search_depth = hash["search_depth"]
      raise Invalid, "search_depth must be an integer >= 0" unless @search_depth.is_a?(Integer) && @search_depth >= 0
      @owner_remotes = parse_owner_remotes(hash["owner_remotes"])
      @author_emails = list(hash, "author_emails").map(&:downcase)
      @window_days = hash["window_days"]
      raise Invalid, "window_days must be a positive integer" unless @window_days.is_a?(Integer) && @window_days.positive?
      @reap_protect = hash["reap_protect"]
      unless @reap_protect.is_a?(Array) && @reap_protect.all? { |x| x.is_a?(String) && !x.empty? }
        raise Invalid, "reap_protect must be a list of tmux session name patterns (globs; [] for none)"
      end
    end

    def read_auth(hash)
      # sign-in: {provider: none} or {provider: <dir>, …its settings}; Busyyaks::Auth.build validates the rest
      @auth = hash["auth"]
      unless @auth.is_a?(Hash) && @auth["provider"].is_a?(String) && !@auth["provider"].empty?
        raise Invalid, "auth must be a mapping with a provider key: none, or a provider directory (README \"Sign-in\")"
      end
    end

    def read_parts(hash)
      # nil = collector: none (bin/launcher checks the paths)
      @agent_collector = part(AgentCollector::Invalid) { AgentCollector.parse(hash["agents"]) }
      @engines = part(Engines::Invalid) { Engines.load(hash["engines"]) }
      # an agent's live terminal in the dashboard (Terminal): {public_host: allow|deny, max_open}
      @terminal = part(Terminal::Invalid) { Terminal.parse!(hash["terminal"]) }
      # GitHub webhooks wake the PR / CI pollers (GithubHook; card #472): none, or {max_body_bytes, wake_seconds}
      @github_hook = part(GithubHook::Invalid) { GithubHook.parse!(hash["github_hook"]) }
      # busyyaks-coder / busyyaks-reviewer on GitHub (GithubBots): null, or {repos, coder, reviewer} — their requests
      # arrive through the webhook, their tokens go into coi boxes: both must be on
      @github_bots = part(GithubBots::Invalid) { GithubBots.parse!(hash["github_bots"]) }
      bots_need!
      # how the github service reads a PR's CI (CiSettings): {max_pending_minutes}; the checks per repo are
      # the projects' ci_required (CiRequired)
      @ci = part(CiSettings::Invalid) { CiSettings.parse!(hash["ci"]) }
      # the skills bin/launcher hands each session it starts (Skills)
      @skills = part(Skills::Invalid) { Skills.settings!(hash["skills"]) }
      # where `yaks update` / Settings → Updates take this checkout's updates from (Updates; card 536)
      @updates = part(Updates::Invalid) { Updates.parse!(hash["updates"]) }
      # how long the MCP call log keeps a row (McpCallLog; card 823): {retention_days}
      @mcp_calls_retention_days = part(McpCallLog::Invalid) { McpCallLog.retention_days!(hash["mcp_calls"]) }
      # how long the agent usage table keeps a row (AgentUsage): {retention_days}
      @usage_retention_days = part(AgentUsage::Invalid) { AgentUsage.retention_days!(hash["usage"]) }
      # what a daily report runner may execute on this host (DailyReportSettings); absent = none
      @daily_report_runners = part(DailyReportSettings::Error) { DailyReportSettings.runners!(hash["daily_report_runners"]) }
    end

    # roots: [{path:, prefix:}] — prefix namespaces the slugs of a nested root ("acme/" → acme/x),
    # so two repos with the same directory name in different roots never collide. Both keys required.
    def parse_roots(value)
      unless value.is_a?(Array) && value.any?
        raise Invalid, "roots must be a non-empty list of {path, prefix}"
      end

      value.map do |r|
        unless r.is_a?(Hash) && r.keys.sort == %w[path prefix]
          raise Invalid, "each root must be a mapping with exactly path and prefix"
        end
        raise Invalid, "root path must be a non-empty string" unless r["path"].is_a?(String) && !r["path"].empty?
        raise Invalid, "root prefix must be a string (may be empty)" unless r["prefix"].is_a?(String)

        { path: r["path"], prefix: r["prefix"] }
      end.tap do |rs|
        dup = rs.group_by { |r| r[:prefix] }.select { |_, v| v.size > 1 }.keys
        raise Invalid, "two roots share prefix #{dup.first.inspect}" if dup.any?
      end
    end

    # the one OwnerRemotes rule (the scanner's `own` flag)
    def parse_owner_remotes(value)
      OwnerRemotes.validate!(value)
    rescue OwnerRemotes::Invalid => e
      raise Invalid, e.message
    end

    def list(hash, key)
      value = hash[key]
      unless value.is_a?(Array) && value.any? && value.all? { |v| v.is_a?(String) && !v.empty? }
        raise Invalid, "#{key} must be a non-empty list of strings"
      end

      value
    end
  end
end
