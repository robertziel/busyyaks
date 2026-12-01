# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/launcher_case"
require_relative "../../lib/busyyaks/hermes_board"
require_relative "../support/auto_loaded"

# A hermes launch: its skills, its overlay, what makes it refused.
class LauncherHermesTest < Minitest::Test
  include LauncherCase

  # hermes: a config without the external_dirs line → hermes (asked in the session's env) lists no busyyaks-session:
  # refused with the file and the line to add, the session killed
  def test_a_hermes_launch_without_the_external_dirs_line_is_refused
    File.write(File.join(@hermes_home, "config.yaml"), YAML.dump("skills" => { "external_dirs" => [] }))
    FileUtils.touch(@hermes)
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    hermes = { "key" => "hermes", "label" => "hermes", "kind" => "hermes", "command" => "hermes", "args" => ["chat"],
               "via_shell" => false, }
    types = AGENTS["agent_types"].map do |t|
      next t unless t["key"] == "plain"

      t.merge("launchers" => t["launchers"] + ["hermes"],
              "model" => t["model"].is_a?(Hash) ? t["model"].merge("hermes" => nil) : t["model"])
    end
    doc = AGENTS.merge("launchers" => AGENTS["launchers"] + [hermes], "agent_types" => types)
    r = ask("op" => "launch", "path" => "/projects/fresh", "session" => "by_fresh_s", "type" => "plain", "launcher" => "hermes",
            "settings" => { "id" => 3, "doc" => doc },
            "vars" => { "slug" => "fresh", "session" => "by_fresh_s", "agent" => "a", "type" => "plain", "cards" => "-" })
    refute r["ok"], r.inspect
    assert_match(/the agent runs without its skills: hermes does not list busyyaks-session-\h{12}: /, r["error"])
    assert_includes r["error"], "#{@hermes_home}/config.yaml needs `- ${BUSYYAKS_SKILLS_DIR}/busyyaks-skills`"
    assert_match(/kill-session -t =by_fresh_s/, tmux_calls)
    refute File.exist?(File.join(@base, "state/skills/by_fresh_s"))
  end

  # the operator: "ensure it works this way for every harness, not only Claude — also Hermes". The real bin/launcher
  # on a hermes launcher: the project's rule is in the entry skill hermes is started with (-s busyyaks-session-<token>,
  # found through this session's BUSYYAKS_SKILLS_DIR only)
  def test_a_hermes_launch_gets_the_same_rules
    r = launch_hermes { agent_rule("fresh", "lead", "Hermes too: run make e2e.\n") }
    assert r["ok"], r.inspect
    assert_equal "loaded", r["project_skills"]
    assert_includes r["skills"].map { |k| k.values_at("name", "source") }, %w[agents/lead project]
    started = tmux_calls.lines.find { |l| l.start_with?("new-session") }
    token = started[/-s busyyaks-session-(\h{12}) /, 1]
    stage = File.join(@base, "state/skills/by_fresh_s")
    assert_includes started, "-e BUSYYAKS_SKILLS_DIR=#{stage} "
    entry = File.join(stage, "busyyaks-skills/busyyaks-session-#{token}/SKILL.md")
    assert_includes File.read(entry), "## Agent type lead (project)\n\nHermes too: run make e2e."
    assert_equal [entry, rule_file("fresh", "lead")].sort, holding("Hermes too: run make e2e.")
    assert_empty(AUTO_LOADED.select { File.exist?(File.join(@projects, "fresh", _1)) })
    refute_includes File.read(File.join(@hermes_home, "config.yaml")), "Hermes too"
  end

  # a hermes launcher (kind hermes): the prompt goes as -q, no trust prompt is answered (it is Claude Code's), and the
  # start counts as up when the pane runs hermes — there is no remote control to wait for
  def test_a_hermes_launch_is_up_when_its_pane_runs_hermes
    r = launch_hermes
    assert_equal [true, "hermes", "on", "hermes"], r.values_at("ok", "kind", "process", "process_name"), r.inspect
    refute r.key?("remote_control"), r.inspect
    started = tmux_calls.lines.find { |l| l.start_with?("new-session") }
    token = started[/-s busyyaks-session-(\h{12}) /, 1]
    refute_nil token, started
    assert_match(/hermes chat -s busyyaks-session-#{token} -q work\\ on\\ fresh/, started)
    stage = File.join(@base, "state/skills/by_fresh_s")
    assert_includes started, "-e BUSYYAKS_SKILLS_DIR=#{stage} ", "the stage reaches hermes through this session's env only"
    entry = File.join(stage, "busyyaks-skills/busyyaks-session-#{token}/SKILL.md")
    assert_match(/\A---\nname: busyyaks-session-#{token}\n/, File.read(entry))
    assert File.file?(File.join(stage, "busyyaks-skills/busyyaks-reviewer-#{token}/SKILL.md"))
    assert_includes File.read(entry), "## Agent type lead (busyyaks)"
    assert_equal %w[core agents/lead critic design qa reviewer security session], r["skills"].map { |k|
 k["name"] }, "lead: core + its part + the on-demand briefs + the entry skill"
    refute_match(/--remote-control/, started)
    refute_match(/send-keys/, tmux_calls, "no trust prompt answered for hermes")
    # the overlay reached it through this session's env, its token only in the 0600 file
    managed = File.join(stage, "hermes-managed")
    assert_includes started, "-e HERMES_MANAGED_DIR=#{managed} "
    assert_equal 0o600, File.stat(File.join(managed, "config.yaml")).mode & 0o777
    # the board token (MCP_BOARD_TOKEN) in this session's own overlay only — never the operator's MCP_TOKEN, never an
    # argv or a log line
    overlay = File.read(File.join(managed, "config.yaml"))
    assert_includes overlay, "Bearer #{BOARD_TOKEN}"
    refute_includes overlay, MCP_TOKEN
    [tmux_calls, File.read(@log)].each { |t| refute_includes t, BOARD_TOKEN }
    refute_includes File.read(File.join(@hermes_home, "config.yaml")), "Bearer", "the operator's config is never written"
    assert_equal ["by_fresh_s"], JSON.parse(File.read(File.join(@base, "state/hermes-board.json"))).map { _1["session"] }
  end

  # the checks run the ALLOWLISTED command; a program a pane's process names is never executed
  def test_the_hermes_checks_never_run_the_panes_program
    FileUtils.mkdir_p(File.dirname(@pane_hermes))
    File.write(@pane_hermes, <<~SH)
      #!/bin/sh
      [ "$1" = chat ] || : > #{@pane_hermes_ran}
      sleep 300
    SH
    File.chmod(0o755, @pane_hermes)
    FileUtils.touch(@hermes)
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    hermes = { "key" => "hermes", "label" => "hermes", "kind" => "hermes", "command" => "hermes", "args" => ["chat"],
               "via_shell" => false, }
    types = AGENTS["agent_types"].map do |t|
      next t unless t["key"] == "plain"

      t.merge("launchers" => t["launchers"] + ["hermes"],
              "model" => t["model"].is_a?(Hash) ? t["model"].merge("hermes" => nil) : t["model"])
    end
    doc = AGENTS.merge("launchers" => AGENTS["launchers"] + [hermes], "agent_types" => types)
    r = ask("op" => "launch", "path" => "/projects/fresh", "session" => "by_fresh_s", "type" => "plain", "launcher" => "hermes",
            "settings" => { "id" => 3, "doc" => doc },
            "vars" => { "slug" => "fresh", "session" => "by_fresh_s", "agent" => "a", "type" => "plain", "cards" => "-" })
    refute File.exist?(@pane_hermes_ran), "the launcher ran the pane's program"
    assert r["ok"], r.inspect
  end

  # Hermes skips MCP discovery when the user's config has no mcp_servers: refused, naming the line, file unchanged
  def test_a_hermes_launch_without_mcp_servers_is_refused_naming_the_line
    config = File.join(@hermes_home, "config.yaml")
    File.write(config, YAML.dump("skills" => { "external_dirs" => ["${BUSYYAKS_SKILLS_DIR}/busyyaks-skills"] }))
    before = File.read(config)
    FileUtils.touch(@hermes)
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    hermes = { "key" => "hermes", "label" => "hermes", "kind" => "hermes", "command" => "hermes", "args" => ["chat"],
               "via_shell" => false, }
    types = AGENTS["agent_types"].map do |t|
      next t unless t["key"] == "plain"

      t.merge("launchers" => t["launchers"] + ["hermes"],
              "model" => t["model"].is_a?(Hash) ? t["model"].merge("hermes" => nil) : t["model"])
    end
    doc = AGENTS.merge("launchers" => AGENTS["launchers"] + [hermes], "agent_types" => types)
    r = ask("op" => "launch", "path" => "/projects/fresh", "session" => "by_fresh_s", "type" => "plain", "launcher" => "hermes",
            "settings" => { "id" => 3, "doc" => doc },
            "vars" => { "slug" => "fresh", "session" => "by_fresh_s", "agent" => "a", "type" => "plain", "cards" => "-" })
    refute r["ok"], r.inspect
    assert_includes r["error"], "#{config} has no mcp_servers"
    assert_includes r["error"], Busyyaks::HermesBoard::INERT
    assert_match(/kill-session -t =by_fresh_s/, tmux_calls)
    refute File.exist?(File.join(@base, "state/skills/by_fresh_s")), "the stage (with the token) is gone"
    assert_equal before, File.read(config)
  end
end
