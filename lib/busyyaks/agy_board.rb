# frozen_string_literal: true

require "fileutils"
require "json"
require_relative "board_mcp"

module Busyyaks
  # What makes an Antigravity CLI (`agy`) session a board agent, per launch and never in the operator's own `~/.gemini`:
  # an overlay HOME in the session's stage, plus `--no-server`, `--add-dir` (skills) and `--settings` (queue mode, MCP
  # tool approval, folder trust). Measured on agy 1.6.4:
  # - workspace `.agents/mcp_config.json` connects lazily after `-i` already sent the first turn (so Turn 1 misses all
  #   board tools) and is blocked in Restricted Mode on untrusted repos; global `<HOME>/.gemini/config/mcp_config.json`
  #   connects at startup (~0.1 s) before Turn 1 fires and works in Restricted Mode. So the stage builds an overlay HOME
  #   linking every entry of the operator's HOME (and `.gemini/` and `.gemini/config/`) except `mcp_config.json`, which
  #   is a 0600 merged copy holding the operator's own global MCP servers plus `busyyaks` (token in that file only, on
  #   no argv, in no log and never in the operator's `~/.gemini/config/mcp_config.json`);
  # - skills go in `<stage>/agy-skills/.agents/skills/<name>/SKILL.md` (names carry a per-launch token so no user skill
  #   shadows them), loaded for this run via `--add-dir <stage>/agy-skills`;
  # - `--settings <stage>/agy/settings.json` (0600, merged read-only over the operator's `settings.json`, never saved by
  #   agy) sets `queuedMessages: "queue"` (mid-turn pings wait for the turn without dropping its answer), `sharedServer:
  #   "off"` + `agentViewOnStart: false` (beside `--no-server`, so each session runs its own embedded language server),
  #   `permissions.allow` + `mcp(busyyaks/*)` (board calls never block on a prompt), and `trustedWorkspaces` with the
  #   skills dir (plus the repo dir only when busyyaks trusts it; any other repo keeps agy's trust prompt for the user).
  # Pure Ruby + stdlib: bin/launcher (host) requires this file alone.
  module AgyBoard
    class Invalid < StandardError; end

    DIR = "agy"
    HOME_DIR = "agy-home"
    SKILLS_DIR = "agy-skills"
    SETTINGS = "settings.json"
    HOME_VAR = "HOME"
    GEMINI = ".gemini"
    CLI_DIR = "antigravity-cli"
    CONFIG_DIR = "config"
    MCP_FILE = "mcp_config.json"
    MCP_ALLOW = "mcp(#{BoardMcp::NAME}/*)"

    module_function

    def mcp!(env)
      BoardMcp.endpoint!(env)
    rescue BoardMcp::Invalid => e
      raise Invalid, e.message
    end

    def home(stage) = File.join(stage, HOME_DIR)
    def skills_root(stage) = File.join(stage, SKILLS_DIR)
    def skills_dir(stage) = File.join(skills_root(stage), ".agents", "skills")
    def settings_path(stage) = File.join(stage, DIR, SETTINGS)
    def mcp_path(stage) = File.join(home(stage), GEMINI, CONFIG_DIR, MCP_FILE)
    def env(stage) = { HOME_VAR => home(stage) }

    # The operator's HOME, with `~/.gemini/antigravity-cli` present (an agy never started here has no login): refused
    # naming the missing dir.
    def user_home!(environ)
      dir = environ[HOME_VAR].to_s
      cli = File.join(dir, GEMINI, CLI_DIR)
      if dir.empty? || !File.directory?(cli)
        raise Invalid, "the Antigravity CLI home #{cli} does not exist: start agy once and log in"
      end

      dir
    end

    # Writes the overlay HOME (0700), merged mcp_config.json (0600) and per-session settings.json (0600) → env for agy
    def stage!(stage, mcp, user_home:, dir:, trusted:)
      stage_home!(stage, mcp, user_home)
      stage_settings!(stage, user_home, dir: dir, trusted: trusted)
      env(stage)
    end

    def stage_home!(stage, mcp, user_home)
      h = home(stage)
      cfg = File.join(h, GEMINI, CONFIG_DIR)
      mkdir_private(h)
      mkdir_private(File.join(h, GEMINI))
      mkdir_private(cfg)
      link_except(user_home, h, GEMINI)
      link_except(File.join(user_home, GEMINI), File.join(h, GEMINI), CONFIG_DIR)
      user_cfg = File.join(user_home, GEMINI, CONFIG_DIR)
      link_except(user_cfg, cfg, MCP_FILE) if File.directory?(user_cfg)
      write_json(mcp_path(stage), merged_mcp(File.join(user_cfg, MCP_FILE), mcp))
    end

    def stage_settings!(stage, user_home, dir:, trusted:)
      mkdir_private(File.join(stage, DIR))
      src = File.join(user_home, GEMINI, CLI_DIR, SETTINGS)
      write_json(settings_path(stage), merged_settings(src, stage: stage, dir: dir, trusted: trusted))
    end

    def merged_mcp(path, mcp)
      doc = read_json(path)
      servers = doc["mcpServers"]
      raise Invalid, "#{path}: mcpServers must be an object" unless servers.nil? || servers.is_a?(Hash)

      entry = { "serverUrl" => mcp.fetch(:url), "headers" => { "Authorization" => "Bearer #{mcp.fetch(:token)}" } }
      doc.merge("mcpServers" => (servers || {}).merge(BoardMcp::NAME => entry))
    end

    def merged_settings(path, stage:, dir:, trusted:)
      doc = read_json(path)
      perms = doc["permissions"]
      raise Invalid, "#{path}: permissions must be an object" unless perms.nil? || perms.is_a?(Hash)

      allow = perms && perms["allow"]
      raise Invalid, "#{path}: permissions.allow must be a list" unless allow.nil? || allow.is_a?(Array)

      ws = doc["trustedWorkspaces"]
      raise Invalid, "#{path}: trustedWorkspaces must be a list" unless ws.nil? || ws.is_a?(Array)

      extra_ws = trusted ? [skills_root(stage), dir] : [skills_root(stage)]
      doc.merge(
        "queuedMessages" => "queue",
        "sharedServer" => "off",
        "agentViewOnStart" => false,
        "permissions" => (perms || {}).merge("allow" => (allow || []) | [MCP_ALLOW]),
        "trustedWorkspaces" => (ws || []) | extra_ws
      )
    end

    def read_json(path)
      return {} unless File.exist?(path)

      raw = File.read(path).strip
      return {} if raw.empty?

      doc = JSON.parse(raw)
      raise Invalid, "#{path} must be a JSON object" unless doc.is_a?(Hash)

      doc
    rescue JSON::ParserError => e
      raise Invalid, "#{path} is not valid JSON: #{e.message}"
    rescue SystemCallError => e
      raise Invalid, "cannot read #{path}: #{e.class}"
    end

    def mkdir_private(dir)
      FileUtils.mkdir_p(dir, mode: 0o700)
      File.chmod(0o700, dir)
    end

    def link_except(src, dest, skip)
      Dir.children(src).sort.each do |name|
        next if name == skip

        File.symlink(File.join(src, name), File.join(dest, name))
      end
    end

    def write_json(path, doc)
      File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.write(JSON.pretty_generate(doc)) }
    end

    # The extra flags of an agy launch: embedded language server, staged skills dir, per-session settings
    def flags(stage) = ["--no-server", "--add-dir", skills_root(stage), "--settings", settings_path(stage)]

    # nil when the running agy has this launch's overlay HOME, standalone server, skills and settings, else why
    def refusal(environ, argv, stage)
      return "its agy runs without this launch's #{HOME_VAR} (#{home(stage)}): it has no board MCP" \
        unless environ[HOME_VAR] == home(stage)
      return "its agy runs without --no-server: it would share another session's server" unless argv.include?("--no-server")
      return "its agy runs without its skills: no --add-dir #{skills_root(stage)}" \
        unless pair?(argv, "--add-dir", skills_root(stage))
      return nil if pair?(argv, "--settings", settings_path(stage))

      "its agy runs without this launch's settings: no --settings #{settings_path(stage)}"
    end

    def pair?(argv, flag, value)
      argv.each_cons(2).any? { |a, b| a == flag && b == value } || argv.include?("#{flag}=#{value}")
    end
  end
end
