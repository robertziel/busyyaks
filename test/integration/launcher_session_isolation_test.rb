# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/launcher_case"

# docs/USE-CASES-session-isolation.md: the live run's checks, without a model or a real session.
class LauncherSessionIsolationTest < Minitest::Test
  include LauncherCase

  # the launched claude's own argv (what the stub tmux was asked to run), as a list of words
  def started_argv = Shellwords.split(File.read(File.join(@base, "command")).chomp.delete_suffix("; exec bash"))

  # U2, the operator: only sessions busyyaks starts get the busyyaks skill and the board. The live run read the argv of
  # the web-launched lead and Sub team: each carries ITS stage as --plugin-dir and <stage>/mcp.json as --mcp-config,
  # both BEFORE the prompt, the prompt opens with /busyyaks:session, and --remote-control <session> is last
  # (the negative — a session started by hand gets none of it — is U1: no_global_skill_test, mcp_test, collector_test)
  def test_a_session_busyyaks_starts_gets_its_skill_and_the_board_lead_and_sub_team_alike
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    assert launch("fresh")["ok"]
    File.write(File.join(@base, "alive"), "=by_fresh_s\n") # the lead runs: its sub team may start under it
    lead_argv = started_argv
    team = "by_fresh_team"
    r = ask("op" => "launch", "path" => "/projects/fresh", "session" => team, "type" => "team", "launcher" => "fullclaude",
            "lead" => "by_fresh_s", "settings" => { "id" => 1, "doc" => AGENTS },
            "vars" => { "slug" => "fresh", "session" => team, "agent" => "a", "type" => "team", "cards" => "-" })
    assert r["ok"], r.inspect
    { "by_fresh_s" => [lead_argv, "lead"], team => [started_argv, "team"] }.each do |session, (argv, type)|
      stage = File.join(@base, "state/skills", session)
      prompt = argv.index { |w| w.start_with?("/busyyaks:session ") }
      refute_nil prompt, "#{session}: a prompt opening with /busyyaks:session in #{argv.inspect}"
      assert_equal "/busyyaks:session Test #{type} session for fresh", argv[prompt][/\A\S+ \S+ \S+ \S+ \S+ \S+/]
      { "--plugin-dir" => stage, "--mcp-config" => File.join(stage, "mcp.json") }.each do |flag, value|
        i = argv.index(flag)
        refute_nil i, "#{session}: #{flag}"
        assert_equal value, argv[i + 1], "#{session}: #{flag} names its own stage"
        assert_operator i, :<, prompt, "#{session}: #{flag} before the prompt"
      end
      assert_equal ["--remote-control", session], argv.last(2)
      assert_equal 0o600, File.stat(File.join(stage, "mcp.json")).mode & 0o777
      assert_includes File.read(File.join(stage, "skills/session/SKILL.md")), "# busyyaks session (agent type #{type})"
    end
  end

  # U3, the operator: "start with BY so we can easily identify and isolate them" — the launcher itself refuses to start
  # a session whose name has no `by_` prefix (whatever the request says), before anything is staged or started
  def test_the_launcher_starts_no_session_whose_name_does_not_start_with_by
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    File.write(@tmux_log, "")
    %w[fresh_s BY_fresh_s by_].each do |name|
      r = ask("op" => "launch", "path" => "/projects/fresh", "session" => name, "type" => "lead", "launcher" => "fullclaude",
              "lead_key" => LEAD_KEY, "settings" => { "id" => 1, "doc" => AGENTS },
              "vars" => { "slug" => "fresh", "session" => name, "agent" => "a", "type" => "lead", "cards" => "-" })
      assert_equal [false, 400], r.values_at("ok", "status"), "#{name}: #{r.inspect}"
      assert_equal "session #{name.inspect} has no \"by_\" prefix: every session busyyaks starts is named so " \
                   "(agent settings session_name)", r["error"]
      refute File.exist?(File.join(@base, "state/skills", name)), "#{name}: nothing staged"
    end
    refute_includes tmux_calls, "new-session", "nothing started"
  end

  # U8, the operator: "when a busyyaks session ends, what it left running in the background is cleaned up". The live
  # run: a busyyaks-by_* scope with no tmux session, then the `sessions` op → stopped, its processes logged. Here a stub
  # systemctl: the scope of the ended session is stopped; the running session's, a hand-run session's (no by_) and any
  # other unit are left
  def test_a_busyyaks_sessions_background_processes_are_stopped_once_the_session_ended
    stub("systemctl", <<~SH)
      echo "$*" >> #{@base}/systemctl.log
      case "$2" in
        list-units) printf '%s\\n' \
          "busyyaks-by_gone_worker.scope loaded active running bash supervise.sh" \
          "busyyaks-by_live_lead.scope loaded active running claude" \
          "busyyaks-hand.scope loaded active running claude" \
          "other.scope loaded active running x" ;;
      esac
      exit 0
    SH
    # tmux ls: by_gone_worker ended; `hand` is NOT listed either — its scope is kept only because it has no by_ prefix
    File.write(File.join(@base, "ls"), "by_live_lead\n")
    restart(START_SECONDS, scopes: { "lead_oomd" => "avoid", "session_memory_max" => "16G" })
    File.write(File.join(@base, "systemctl.log"), "")
    assert ask("op" => "sessions")["ok"]
    stops = File.readlines(File.join(@base, "systemctl.log"), chomp: true).grep(/\A--user stop /)
    assert_equal ["--user stop busyyaks-by_gone_worker.scope"], stops
    assert_match(/scope sweep \(sessions\): busyyaks-by_gone_worker.scope stopped · no processes/, File.read(@log))
    # systemctl unreadable: nothing stopped, the skip said — never read as "no scopes"
    stub("systemctl", "echo \"$*\" >> #{@base}/systemctl.log; echo 'Failed to connect to bus' >&2; exit 1")
    File.write(File.join(@base, "systemctl.log"), "")
    ask("op" => "sessions")
    refute_match(/ stop /, File.read(File.join(@base, "systemctl.log")))
    assert_match(/scope sweep skipped \(sessions\): systemctl: Failed to connect to bus/, File.read(@log))
  end

  # U7, the operator: nothing busyyaks in any global harness setting. A hermes launch reads the operator's
  # ~/.hermes/config.yaml and writes nothing into it, and a claude launch nothing into the launcher's HOME (no
  # ~/.claude.json, ~/.claude/, ~/.codex): every file a session gets lives in its own stage
  def test_a_launch_writes_nothing_into_any_harness_settings_of_the_user
    files = lambda do |dir|
      Dir.glob("**/*", File::FNM_DOTMATCH, base: dir).sort.to_h do |f|
        [f, File.file?(File.join(dir, f)) && File.binread(File.join(dir, f))]
      end
    end
    before = files.(@hermes_home)
    assert launch_hermes["ok"]
    assert_equal before, files.(@hermes_home), "the operator's hermes config: byte for byte"
    FileUtils.rm_f(@hermes) # the next pane runs claude
    ask("op" => "create", "root" => "/projects", "name" => "two", "url" => "")
    assert launch("two")["ok"]
    assert_empty Dir.children(@home), "no ~/.claude.json, ~/.claude, ~/.codex, ~/.hermes"
  end
end
