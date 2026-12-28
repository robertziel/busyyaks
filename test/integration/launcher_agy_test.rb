# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/launcher_case"

# Antigravity CLI (`agy`) started through the real bin/launcher process: overlay HOME with merged MCP config (0600,
# token there only), staged skills via `--add-dir`, `--no-server`, `--settings` (queue mode, `mcp(busyyaks/*)` allow,
# folder trust), the operator's `~/.gemini` untouched, and refusal when the running process drops them.
class LauncherAgyTest < Minitest::Test
  include LauncherCase

  AGY_MODEL = "gemini-4-neon-high"
  AGY_INV = { "kind" => "agy", "command" => "agy", "args" => [], "via_shell" => false }.freeze

  def write_config(start_seconds, scopes: nil, sandbox: nil, github_bots: nil, trusted: [])
    launch = { "trusted_paths" => trusted, "commands" => INVOCATIONS + [AGY_INV], "start_seconds" => start_seconds,
               "tmux" => "tmux", }.compact
    launch["scopes"] = scopes
    launch["sandbox"] = sandbox
    File.write(File.join(@co, "config/busyyaks.yml"), YAML.dump(
      "roots" => [{ "path" => "/projects", "prefix" => "" }], "search_depth" => 2,
      "owner_remotes" => ["github.com/you/"], "author_emails" => ["you@example.com"], "window_days" => 7,
      "reap_protect" => [], "auth" => { "provider" => "none" }, "agents" => { "collector" => "none" },
      "terminal" => { "public_host" => "deny", "max_open" => 4 }, "github_hook" => "none", "github_bots" => github_bots,
      "ci" => { "max_pending_minutes" => 60 },
      "skills" => { "max_bytes" => 65_536, "max_start_bytes" => 32_768, "project" => "allow", "local_dir" => nil },
      "launch" => launch
    ))
  end

  def make_agents
    super
    FileUtils.cp(Open3.capture2("sh", "-c", "command -v bash").first.strip, File.join(@bin, "agy"))
    @agy_mode = File.join(@base, "agy_mode")
    @agy_drop = File.join(@base, "agy_drop")
  end

  def tmux_new_session
    <<~SH
      echo "$*" >> #{@tmux_log}
      case "$1" in
        new-session)
          for a; do cmd=$a; done
          printf '%s\n' "$cmd" > #{@base}/command
          for a; do case "$a" in HOME=*) export "$a" ;; esac; done
          while [ "$1" != -s ]; do shift; done
          if [ -e #{@agy_mode} ]; then
            ad=$(printf '%s' "$cmd" | sed -nE 's/.*--add-dir ([^ ]+).*/\\1/p')
            sf=$(printf '%s' "$cmd" | sed -nE 's/.*--settings ([^ ]+).*/\\1/p')
            if [ -e #{@agy_drop} ]; then
              setsid #{@bin}/agy -c 'sleep 300; :' --add-dir "$ad" --settings "$sf" >/dev/null 2>&1 &
            else
              setsid #{@bin}/agy -c 'sleep 300; :' --no-server --add-dir "$ad" --settings "$sf" >/dev/null 2>&1 &
            fi
            echo $! >> #{@pids}; echo $! > #{@base}/pane.pid; echo "$2" > #{@base}/pane.name; exit 0
          fi
      esac
      #{super}
    SH
  end

  def agy_doc
    agy = { "key" => "agy", "label" => "agy", "kind" => "agy", "command" => "agy", "args" => [],
            "via_shell" => false, "models" => [AGY_MODEL], }
    ts = AGENTS["agent_types"].map do |t|
      t.merge("launchers" => t["launchers"] + ["agy"], "model" => t["model"].merge("agy" => AGY_MODEL))
    end
    subs = AGENTS["subagents"].map { |s| s.merge("model" => s["model"].merge("agy" => AGY_MODEL)) }
    AGENTS.merge("launchers" => AGENTS["launchers"] + [agy], "agent_types" => ts, "subagents" => subs)
  end

  def prepare_agy_home
    FileUtils.mkdir_p([File.join(@home, ".gemini/antigravity-cli"), File.join(@home, ".gemini/config")])
    File.write(File.join(@home, ".gemini/config/mcp_config.json"),
               JSON.pretty_generate("mcpServers" => { "mine" => { "command" => "echo" } }))
    File.write(File.join(@home, ".gemini/antigravity-cli/settings.json"),
               JSON.pretty_generate("colorScheme" => "dark"))
  end

  def launch_agy(name = "fresh")
    ask("op" => "launch", "path" => "/projects/#{name}", "session" => "by_#{name}_s", "type" => "lead",
        "launcher" => "agy", "lead_key" => LEAD_KEY, "settings" => { "id" => 3, "doc" => agy_doc },
        "vars" => { "slug" => name, "session" => "by_#{name}_s", "agent" => "a", "type" => "lead", "cards" => "-" })
  end

  def test_an_agy_launch_stages_overlay_skills_and_settings_and_keeps_user_gemini_untouched
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    prepare_agy_home
    before_mcp = File.binread(File.join(@home, ".gemini/config/mcp_config.json"))
    before_set = File.binread(File.join(@home, ".gemini/antigravity-cli/settings.json"))
    FileUtils.touch(@agy_mode)

    r = launch_agy
    assert_equal [true, "on", "agy", "agy"], r.values_at("ok", "process", "process_name", "kind"), r.inspect

    stage = File.join(@base, "state/skills/by_fresh_s")
    argv = Shellwords.split(File.read(File.join(@base, "command")).chomp.delete_suffix("; exec bash"))
    assert_equal ["agy", "--model", AGY_MODEL, "--no-server", "--add-dir", File.join(stage, "agy-skills"),
                  "--settings", File.join(stage, "agy/settings.json"), "-i",], argv[0, 9]
    assert_match(%r{\A/busyyaks-session-\h{12} Test lead session for fresh}, argv[9])

    mcp = JSON.parse(File.read(File.join(stage, "agy-home/.gemini/config/mcp_config.json")))
    assert_equal({ "command" => "echo" }, mcp.dig("mcpServers", "mine"))
    assert_equal({ "serverUrl" => "http://127.0.0.1:8081/mcp", "headers" => { "Authorization" => "Bearer #{BOARD_TOKEN}" } },
                 mcp.dig("mcpServers", "busyyaks"))
    settings = JSON.parse(File.read(File.join(stage, "agy/settings.json")))
    assert_equal ["queue", "off", false, "dark"],
                 settings.values_at("queuedMessages", "sharedServer", "agentViewOnStart", "colorScheme")
    assert_includes settings.dig("permissions", "allow"), "mcp(busyyaks/*)"
    assert_includes settings["trustedWorkspaces"], File.realpath(File.join(@projects, "fresh"))

    assert_equal before_mcp, File.binread(File.join(@home, ".gemini/config/mcp_config.json"))
    assert_equal before_set, File.binread(File.join(@home, ".gemini/antigravity-cli/settings.json"))
    [tmux_calls, File.read(@log)].each { |t| refute_includes t, BOARD_TOKEN }
  end

  def test_an_agy_launch_without_user_home_or_no_server_is_refused
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    r = launch_agy
    refute r["ok"], r.inspect
    assert_match(/the Antigravity CLI home .* does not exist/, r["error"])
    refute File.exist?(File.join(@base, "state/skills/by_fresh_s"))

    prepare_agy_home
    FileUtils.touch([@agy_mode, @agy_drop])
    r = launch_agy
    refute r["ok"], r.inspect
    assert_equal 422, r["status"]
    assert_match(/its agy runs without --no-server/, r["error"])
    assert_match(/kill-session -t =by_fresh_s/, tmux_calls)
    refute File.exist?(File.join(@base, "state/skills/by_fresh_s"))
  end
end
