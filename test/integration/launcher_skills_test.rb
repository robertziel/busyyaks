# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/launcher_case"

# The skills and the board's MCP a launched session gets: its own stage, how long that lives, a launch without them.
class LauncherSkillsTest < Minitest::Test
  include LauncherCase

  # A claude_code launch hands its session busyyaks's skills for its type through --plugin-dir <stage> (a
  # copy under LAUNCHER_STATE_DIR, 0700) and a prompt opening with /busyyaks:session; --remote-control stays last
  def test_a_claude_launch_carries_its_staged_skills
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    r = launch("fresh")
    assert r["ok"], r.inspect
    stage = File.join(@base, "state/skills/by_fresh_s")
    argv = Shellwords.split(File.read(File.join(@base, "command")).chomp.delete_suffix("; exec bash"))
    i = argv.index("--plugin-dir")
    assert_equal stage, argv[i + 1]
    assert argv[i + 2].start_with?("/busyyaks:session Test lead session for fresh"), argv.inspect
    assert_equal ["--remote-control", "by_fresh_s"], argv.last(2)
    assert_equal %w[core agents/lead critic design github-reviewer] +
                     %w[implement pr-description pr-picture qa reviewer security session],
                 r["skills"].map { |k| k["name"] }
    assert_equal "none", r["project_skills"]
    assert_equal 0o700, File.stat(stage).mode & 0o777
    assert_equal({ "name" => "busyyaks" }, JSON.parse(File.read(File.join(stage, ".claude-plugin/plugin.json"))))
    entry = File.read(File.join(stage, "skills/session/SKILL.md"))
    assert_includes entry, "# busyyaks session (agent type lead)"
    assert_includes entry, "## Agent type lead (busyyaks)"
    assert_includes entry, "`busyyaks:reviewer`", "an on-demand skill is listed by its plugin name"
    refute_includes entry, "## reviewer"
    refute_includes entry, "Agent type worker", "a worker's part is not a lead's"
    assert_match(%r{skills core\(busyyaks,start,\h{12}\) agents/lead\(busyyaks,start,\h{12}\)}, File.read(@log))
    assert_empty Dir.children(@home), "nothing installed user-wide (no ~/.claude/skills, no plugin install)"
  end

  # busyyaks's core skill is missing: refused before tmux starts anything, no stage left
  def test_a_launch_with_a_broken_skill_set_is_refused_before_it_starts
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    FileUtils.rm_rf(File.join(@co, "skills/busyyaks/core"))
    File.write(@tmux_log, "")
    r = launch("fresh")
    refute r["ok"], r.inspect
    assert_match(%r{\Askills: .*/skills/busyyaks/core/SKILL.md missing \(every session starts with it\)}, r["error"])
    refute_includes tmux_calls, "new-session", "nothing started"
    refute File.exist?(File.join(@base, "state/skills/by_fresh_s"))
  end

  # an agent that comes up WITHOUT the stage (a launcher function dropping the extra flags): refused, killed, stage gone
  def test_an_agent_up_without_its_skills_is_refused
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    FileUtils.touch(@noplugin)
    r = launch("fresh")
    refute r["ok"], r.inspect
    assert_match(/\Aby_fresh_s did not start: the agent runs without its skills: no --plugin-dir /, r["error"])
    assert_match(/kill-session -t =by_fresh_s/, tmux_calls)
    refute File.exist?(File.join(@base, "state/skills/by_fresh_s"))
  end

  # The board's MCP reaches a session busyyaks launches only through its own --mcp-config <stage>/mcp.json (MCP_BOARD_TOKEN,
  # 0600 in the 0700 stage): an agent up without it would work the board with nothing — refused and killed
  def test_an_agent_up_without_the_board_mcp_is_refused
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    FileUtils.touch(@nomcp)
    r = launch("fresh")
    refute r["ok"], r.inspect
    assert_match(/\Aby_fresh_s did not start: the agent runs without the board's MCP: no --mcp-config /, r["error"])
    assert_match(/kill-session -t =by_fresh_s/, tmux_calls)
  end

  # a session busyyaks launches gets the board token in its own stage file — never in an argv, a tmux call or a log
  def test_a_claude_launch_carries_the_board_mcp_in_its_own_stage
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    r = launch("fresh")
    assert r["ok"], r.inspect
    path = File.join(@base, "state/skills/by_fresh_s/mcp.json")
    assert_equal 0o600, File.stat(path).mode & 0o777
    doc = JSON.parse(File.read(path))
    want = { "type" => "http", "url" => "http://127.0.0.1:8081/mcp",
             "headers" => { "Authorization" => "Bearer #{BOARD_TOKEN}" }, }
    assert_equal(want,
                 doc.dig("mcpServers", "busyyaks"))
    [tmux_calls, File.read(@log)].each { |t| refute_includes t, BOARD_TOKEN }
    refute_includes File.read(path), MCP_TOKEN
  end

  # a stage lives while its session does: the next launch removes the stage of a session tmux no longer lists
  def test_the_stage_of_an_ended_session_is_removed
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    ask("op" => "create", "root" => "/projects", "name" => "two", "url" => "")
    assert launch("fresh")["ok"]
    assert File.directory?(File.join(@base, "state/skills/by_fresh_s"))
    File.write(File.join(@base, "ls"), "") # tmux ls: by_fresh_s is gone
    FileUtils.rm_f(File.join(@base, "pane.pid"))
    assert launch("two")["ok"]
    refute File.exist?(File.join(@base, "state/skills/by_fresh_s"))
    assert File.directory?(File.join(@base, "state/skills/by_two_s"))
  end

  # the notifier's watch pass asks `sessions`: a stage goes within a pass of its session's end
  def test_the_sessions_op_removes_the_stage_of_an_ended_session
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    assert launch("fresh")["ok"]
    File.write(File.join(@base, "ls"), "") # tmux ls: by_fresh_s is gone
    assert ask("op" => "sessions")["ok"]
    refute File.exist?(File.join(@base, "state/skills/by_fresh_s"))
    assert_match(/skills sweep \(sessions\): removed by_fresh_s/, File.read(@log))
  end

  # tmux unreadable (ls fails, not "no server"): nothing removed, and the log says the sweep was skipped and why
  def test_a_failed_tmux_ls_never_removes_a_stage
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    assert launch("fresh")["ok"]
    FileUtils.rm_f(File.join(@base, "ls")) # the stub's ls exits 1, no output
    ask("op" => "sessions")
    assert File.directory?(File.join(@base, "state/skills/by_fresh_s"))
    assert_match(/skills sweep skipped \(sessions\): tmux ls failed: no output/, File.read(@log))
  end

  # tmux's real "no server" answers (no server running / the socket missing) = no sessions: the stage goes; any other
  # error (a socket it may not open: Permission denied) = tmux unreadable: kept, the skip logged
  def test_only_a_real_no_server_answer_counts_as_no_sessions
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    assert launch("fresh")["ok"]
    stage = File.join(@base, "state/skills/by_fresh_s")
    FileUtils.rm_f(File.join(@base, "ls"))
    File.write(File.join(@base, "ls_err"), "error connecting to /tmp/tmux-1000/default (Permission denied)\n")
    ask("op" => "sessions")
    assert File.directory?(stage)
    assert_match(/skills sweep skipped \(sessions\): tmux ls failed: error connecting to .*\(Permission denied\)/,
File.read(@log))
    ["no server running on /tmp/tmux-1000/default", "error connecting to /tmp/tmux-1000/default (No such file or directory)"]
      .each do |msg|
        FileUtils.mkdir_p(stage)
        File.write(File.join(@base, "ls_err"), "#{msg}\n")
        ask("op" => "sessions")
        refute File.exist?(stage), msg
      end
  end
end
