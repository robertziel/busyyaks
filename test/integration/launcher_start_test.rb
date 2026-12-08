# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/launcher_case"

# The checks around a session's start: claude came up or the launch is refused, only allowlisted commands,
# a worker only under its board's lead.
class LauncherStartTest < Minitest::Test
  include LauncherCase

  # claude never came up (it refused to start; the pane is a bare shell): the launch is refused with the pane's last
  # lines and the session killed — never an ok the engine would register an owner on
  def test_a_launch_without_claude_remote_control_is_refused_and_killed
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    File.write(@refuse, "")
    r = launch("fresh")
    refute r["ok"], r.inspect
    assert_equal 422, r["status"]
    assert_match(/\Aby_fresh_s did not start: the command exited after \d+s, no claude --remote-control by_fresh_s: /,
r["error"])
    assert_match(/: Temp directory .* owned by uid 0/, r["error"])
    assert_match(/kill-session -t =by_fresh_s/, tmux_calls)
  end

  def test_a_refused_launch_whose_kill_failed_says_the_session_still_runs
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    File.write(@refuse, "")
    File.write(File.join(@base, "nokill"), "")
    r = launch("fresh")
    assert_equal [false, 422], r.values_at("ok", "status"), r.inspect
    assert_match(/kill-session failed \(server busy\): the tmux session by_fresh_s is still running\z/, r["error"])
  end

  def test_a_launch_with_claude_remote_control_up_is_ok_and_kept
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    r = launch("fresh")
    assert_equal [true, "on", "by_fresh_s"], r.values_at("ok", "remote_control", "remote_control_name"), r.inspect
    refute_includes tmux_calls, "kill-session"
  end

  # card 744: a type with no model on its harness: the harness's own pick — no model flag on the argv, the launch runs
  def test_a_launch_with_no_model_runs_the_harness_own_pick
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    nulls = AGENTS.merge("agent_types" => AGENTS["agent_types"].map do |t|
      t["key"] == "lead" ? t.merge("model" => t["model"].merge("fullclaude" => nil)) : t
    end)
    r = lead_launch("settings" => { "id" => 2, "doc" => nulls })
    assert r["ok"], r.inspect
    started = tmux_calls.lines.find { |l| l.start_with?("new-session") }
    refute_includes started, "--model", "no model flag: the harness picks its own model"
    assert_includes started, "claude --permission-mode bypassPermissions ", "the launch's own argv"
    entry = File.read(File.join(@base, "state/skills/by_fresh_s/skills/session/SKILL.md"))
    assert_includes entry, "workers, dispatched with `model: \"haiku\"`", "each role's id stays pinned"
    refute_includes entry, "{{model:", "no placeholder left"
  end

  # card 744: no overrides carried, an override the settings refuse, or a subagent with no model on that harness
  # → refused before tmux starts or anything is staged
  def test_a_launch_without_a_model_for_its_pair_is_refused_before_tmux
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    r = lead_launch("models" => nil)
    assert_match(/models \{id, doc\} are required/, r["error"])
    r = lead_launch("models" => { "id" => 4, "doc" => { "types" => { "lead" => { "fullclaude" => "gpt-x" } } } })
    assert_match(/revision 1: override for agent type lead on fullclaude: gpt-x is not a model the fullclaude/, r["error"])
    subs = AGENTS["subagents"].map { |x| x["key"] == "qa" ? x.merge("model" => x["model"].merge("fullclaude" => nil)) : x }
    r = lead_launch("settings" => { "id" => 3, "doc" => AGENTS.merge("subagents" => subs) })
    assert_equal "models: subagent qa has no model on fullclaude: set it on Settings → Agents & launchers", r["error"]
    refute_includes tmux_calls, "new-session", "nothing was started"
    refute File.exist?(File.join(@base, "state/skills/by_fresh_s")), "nothing was staged"
  end

  # a role on @session (a claude_code launcher) runs the session's own model — the launch goes on and
  # busyyaks's skills dispatch it with no model argument, the entry table saying so
  def test_a_role_on_the_sessions_model_is_dispatched_with_no_model_argument
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    subs = AGENTS["subagents"].map do |x|
      %w[qa supervisor].include?(x["key"]) ? x.merge("model" => x["model"].merge("fullclaude" => "@session")) : x
    end
    r = lead_launch("settings" => { "id" => 3, "doc" => AGENTS.merge("subagents" => subs) })
    assert r["ok"], r.inspect
    entry = File.read(File.join(@base, "state/skills/by_fresh_s/skills/session/SKILL.md"))
    assert_includes entry, "| qa | the session's own (no `model` argument) |"
    assert_includes entry, "workers, dispatched with no `model` argument (the session's own model). Stuck"
    qa = File.read(File.join(@base, "state/skills/by_fresh_s/skills/qa/SKILL.md"))
    assert_includes qa, "Dispatch a fresh subagent with no `model` argument (the session's own model)."
  end

  # a launch runs the effective model of its type on its harness for that project — the project's override
  # over the global one — and its skills say each subagent's, every placeholder written as the role's id
  def test_a_launch_runs_its_projects_effective_models
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    r = lead_launch("models" => { "id" => 5, "doc" => { "types" => { "lead" => { "fullclaude" => "sonnet" } },
                                                         "subagents" => { "reviewer" => { "fullclaude" => "opus" } }, }, })
    assert r["ok"], r.inspect
    started = tmux_calls.lines.find { |l| l.start_with?("new-session") }
    assert_includes started, "claude --permission-mode bypassPermissions --model sonnet ", "the override wins"
    entry = File.read(File.join(@base, "state/skills/by_fresh_s/skills/session/SKILL.md"))
    assert_includes entry, "| reviewer | `opus` |"
    assert_includes entry, "| qa | `sonnet` |", "the rest stay global"
    assert_includes entry, "workers, dispatched with `model: \"haiku\"`", "the lead's skill, its placeholder written"
    refute_includes entry, "{{model:"
  end

  def lead_launch(over)
    ask({ "op" => "launch", "path" => "/projects/fresh", "session" => "by_fresh_s", "type" => "lead",
          "launcher" => "fullclaude", "lead_key" => LEAD_KEY, "settings" => { "id" => 1, "doc" => AGENTS },
          "vars" => { "slug" => "fresh", "session" => "by_fresh_s", "agent" => "a", "type" => "lead", "cards" => "-" },
        }.merge(over))
  end

  # a launch runs the agent settings revision it carries, and only commands on launch.commands — a revision
  # naming any other command (written from the dashboard) is refused before tmux starts anything; none carried → refused
  def test_a_revision_with_a_command_off_the_host_allowlist_is_refused_before_tmux
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    launchers = AGENTS["launchers"].map { |l| l["key"] == "fullclaude" ? l.merge("command" => "bash") : l }
    doc = AGENTS.merge("launchers" => launchers)
    r = ask("op" => "launch", "path" => "/projects/fresh", "session" => "by_fresh_s", "type" => "lead",
            "launcher" => "fullclaude",
            "lead_key" => LEAD_KEY,
            "settings" => { "id" => 7, "doc" => doc },
            "vars" => { "slug" => "fresh", "session" => "by_fresh_s", "agent" => "a", "type" => "lead", "cards" => "-" })
    refute r["ok"], r.inspect
    assert r["error"].start_with?("agent settings revision 7: launcher fullclaude " \
                                  "(claude_code: bash --permission-mode bypassPermissions): not an invocation on this " \
                                  "host's allowlist config/busyyaks.yml launch.commands"), r["error"]
    r = ask("op" => "launch", "path" => "/projects/fresh", "session" => "by_fresh_s", "type" => "lead",
            "launcher" => "fullclaude",
            "lead_key" => LEAD_KEY,
            "vars" => { "slug" => "fresh", "session" => "by_fresh_s", "agent" => "a", "type" => "lead", "cards" => "-" })
    assert_match(/settings \{id, doc\} are required/, r["error"])
    # a prompt starting with "-" (an option of the allowlisted command) is refused before tmux too
    types = AGENTS["agent_types"].map { |t| t["key"] == "lead" ? t.merge("prompt" => "--mcp-config=/tmp/x {slug}") : t }
    r = ask("op" => "launch", "path" => "/projects/fresh", "session" => "by_fresh_s", "type" => "lead",
            "launcher" => "fullclaude",
            "lead_key" => LEAD_KEY,
            "settings" => { "id" => 8, "doc" => AGENTS.merge("agent_types" => types) },
            "vars" => { "slug" => "fresh", "session" => "by_fresh_s", "agent" => "a", "type" => "lead", "cards" => "-" })
    assert_match(/agent settings revision 8: agent_types\[lead\].prompt must not start with "-"/, r["error"])
    refute_includes tmux_calls, "new-session", "nothing was started"
  end

  # bin/launcher refuses a bare pane after BARE_CHECKS looks 1 s apart: the seconds it reports are at least that many
  # sleeps (its start clock floors)
  BARE_SLEEPS = File.read(File.expand_path("../../bin/launcher", __dir__))[/^BARE_CHECKS = (\d+)$/, 1].to_i - 1

  # a refusal "at once": the command-exited reason (never the start_seconds one), and the seconds it names are the
  # launch's own clock, bounded from below on both sides — at least the launcher's own sleeps, and the call took at
  # least that long (no upper bound on real time, which a loaded runner breaks: 3.02 s against a 3 s bound
  # in one run)
  def assert_refused_at_once(session, &launch)
    reported = ->(r) { r["error"][/the command exited after (\d+)s/, 1].to_i }
    r = Elapsed.at_least(reported, "the error's seconds are the launch's clock", &launch)
    assert_equal [false, 422], r.values_at("ok", "status"), r.inspect
    m = r["error"].match(/\A#{session} did not start: the command exited after (\d+)s, no claude --remote-control #{session}: /)
    assert m, r["error"]
    assert_operator m[1].to_i, :>=, BARE_SLEEPS, "the reported seconds are the launch's clock, not a constant: #{r['error']}"
    refute_match(/launch\.start_seconds/, r["error"], "refused on the exit, not after the start wait")
    r
  end

  # a wrapper (a shell function starting a gateway, an ssh forward) that works longer than the old fixed 12 s, then
  # execs claude --remote-control: up, kept
  def test_a_slow_wrapper_that_then_starts_claude_is_ok
    planted("slow")
    File.write(@pane,
"sleep 13; exec #{@bin}/claude -c 'sleep 300; :' --mcp-config \"$3\" --plugin-dir \"$2\" --remote-control \"$1\"\n")
    r = Elapsed.at_least(12, "the wrapper's 13 s were waited out") { launch("slow") }
    assert_equal [true, "on", "by_slow_s"], r.values_at("ok", "remote_control", "remote_control_name"), r.inspect
    refute_includes tmux_calls, "kill-session"
  end

  # the command exited into the pane's bare shell: refused at once (3 checks), well before launch.start_seconds
  def test_a_command_that_exits_at_once_is_refused_fast_with_the_pane_tail
    planted("gone")
    File.write(@refuse, "")
    r = assert_refused_at_once("by_gone_s") { launch("gone") }
    assert_match(/: Temp directory/, r["error"])
    assert_match(/kill-session -t =by_gone_s/, tmux_calls)
  end

  # a command that keeps working and never starts claude: refused once launch.start_seconds passed
  def test_a_command_that_never_starts_claude_is_refused_after_start_seconds
    restart(4)
    planted("stuck")
    File.write(@pane, "sleep 30; :\n")
    r = Elapsed.at_least(4, "launch.start_seconds 4 waited out") { launch("stuck") }
    assert_equal [false, 422], r.values_at("ok", "status"), r.inspect
    m = r["error"].match(
      /\Aby_stuck_s did not start: no claude --remote-control by_stuck_s after (\d+)s \(launch.start_seconds 4\)/
    )
    assert m, r["error"]
    assert_operator m[1].to_i, :>=, 4
    assert_match(/kill-session -t =by_stuck_s/, tmux_calls)
  end

  # a pane that merely looks like a dialog, with no claude process: a failed start, never a kept session
  def test_a_dialog_looking_pane_without_claude_is_refused
    planted("dlg")
    File.write(@refuse, "")
    File.write(@dialog, "")
    r = launch("dlg")
    assert_equal [false, 422], r.values_at("ok", "status"), r.inspect
    assert_match(/\Aby_dlg_s did not start: the command exited after \d+s, no claude --remote-control by_dlg_s: /, r["error"])
    assert_match(/: Do you want to proceed/, r["error"])
    assert_match(/kill-session -t =by_dlg_s/, tmux_calls)
  end

  # lead-first boards, checked by the launcher itself: a lead's key is kept in the launcher's state
  # (leads.json, with its session, type and repo dir) — never in the tmux session, the log or an answer but the
  # lead_key op's; a worker starts only under a lead THIS launcher started for the same repo dir, while it runs
  def test_the_launcher_keeps_the_lead_key_and_a_worker_needs_its_own_boards_running_lead
    %w[fresh other].each { |n| ask("op" => "create", "root" => "/projects", "name" => n, "url" => "") }
    r = launch("fresh")
    assert r["ok"], r.inspect
    assert_the_lead_key_is_kept_only_in_the_launchers_state(r)
    File.write(@tmux_log, "")
    assert_a_start_outside_its_boards_lead_is_refused
    # a revision with a worker under no lead does not even load (review round 1, blocker)
    unled = ->(t) { t["key"] == "worker" ? t.except("under", "launchable") : t }
    leaderless = AGENTS.merge("agent_types" => AGENTS["agent_types"].map(&unled))
    r = req("fresh", "by_w1", "worker", "lead" => "by_fresh_s", "settings" => { "id" => 9, "doc" => leaderless })
    assert_match(/agent settings revision 9: .*agent_types\[worker\] runs without a lead/, r["error"])
    refute_includes tmux_calls, "new-session", "nothing was started"
    r = req("fresh", "by_w1", "worker", "lead" => "by_fresh_s")
    assert r["ok"], r.inspect
    refute_includes tmux_calls, LEAD_KEY
  end

  # r = the lead's launch, answered; its tmux session runs from here on
  def assert_the_lead_key_is_kept_only_in_the_launchers_state(r)
    refute_includes tmux_calls, LEAD_KEY, "never in the tmux session (no -e, no env)"
    refute_includes File.read(@log), LEAD_KEY, "never logged"
    refute_includes JSON.generate(r), LEAD_KEY, "never answered"
    leads = JSON.parse(File.read(File.join(@base, "state/leads.json")))
    assert_equal [["by_fresh_s", "lead", File.realpath(File.join(@projects, "fresh")), LEAD_KEY]],
                 leads.map { |e| e.values_at("session", "type", "dir", "key") }
    assert_equal "600", format("%o", File.stat(File.join(@base, "state/leads.json")).mode & 0o777)
    assert_match(/by_fresh_s: its tmux session is not running/, ask("op" => "lead_key", "session" => "by_fresh_s")["error"])
    File.write(File.join(@base, "alive"), "=by_fresh_s\n")
    assert_equal [true, LEAD_KEY], ask("op" => "lead_key", "session" => "by_fresh_s").values_at("ok", "key")
    assert_match(/nobody: no lead this launcher started/, ask("op" => "lead_key", "session" => "nobody")["error"])
  end

  def req(dir, s, t, over = {})
    vars = { "slug" => dir, "session" => s, "agent" => "a", "type" => t, "cards" => "-" }
    ask({ "op" => "launch", "path" => "/projects/#{dir}", "launcher" => "fullclaude", "session" => s, "type" => t,
          "settings" => { "id" => 1, "doc" => AGENTS }, "vars" => vars, }.merge(over))
  end

  def assert_a_start_outside_its_boards_lead_is_refused
    assert_match(/needs its lead key/, req("fresh", "by_l2", "lead")["error"])
    assert_match(/needs its lead key/, req("fresh", "by_l2", "lead", "lead_key" => "x")["error"])
    assert_match(/runs under no lead/, req("fresh", "by_l2", "lead", "lead_key" => LEAD_KEY, "lead" => "by_fresh_s")["error"])
    assert_match(/runs under the board's lead: no lead session given/, req("fresh", "by_w1", "worker")["error"])
    assert_match(/by_gone_s is no lead this launcher started/, req("fresh", "by_w1", "worker", "lead" => "by_gone_s")["error"])
    assert_match(%r{by_fresh_s leads .*/fresh, not .*/other: a session runs under its own board's lead},
                 req("other", "by_w1", "worker", "lead" => "by_fresh_s")["error"])
    assert_match(/a plain session gets no lead key/, req("fresh", "by_p1", "plain", "lead_key" => LEAD_KEY)["error"])
  end

  # launch.start_seconds is required: the launcher refuses to start without it, or with one out of 1..600
  def test_the_launcher_refuses_to_start_without_a_valid_start_seconds
    Process.kill("TERM", @pid)
    Process.wait(@pid)
    @pid = nil
    [nil, 0, 601, "30"].each do |v|
      write_config(v)
      pid = Process.spawn(*HostProgram.command({}, @co, "launcher", base: @base), %i[out err] => [@log, "w"])
      _p, st = Process.wait2(pid)
      refute st.success?, v.inspect
      assert_match(/launch.start_seconds must be an integer 1..600/, File.read(@log), v.inspect)
    end
  end

  # --check (card 777, what the installers run): every start check, then exit 0 without binding the socket; a refused
  # config fails it as it fails a start
  def test_check_reads_the_config_and_binds_nothing
    Process.kill("TERM", @pid)
    Process.wait(@pid)
    @pid = nil
    sock = File.join(@base, "run/launcher.sock")
    refute File.exist?(sock)
    pid = Process.spawn(*HostProgram.command({}, @co, "launcher", "--check", base: @base), %i[out err] => [@log, "w"])
    _p, st = Process.wait2(pid)
    assert st.success?, File.read(@log)
    assert_match(%r{\Alauncher: ok · socket #{Regexp.escape(sock)} · tmux tmux$}, File.read(@log))
    refute File.exist?(sock), "--check binds no socket"
    write_config(0)
    pid = Process.spawn(*HostProgram.command({}, @co, "launcher", "--check", base: @base), %i[out err] => [@log, "w"])
    refute Process.wait2(pid).last.success?
    assert_match(/launch.start_seconds must be an integer 1..600/, File.read(@log))
    pid = Process.spawn(*HostProgram.command({}, @co, "launcher", "--nope", base: @base), %i[out err] => [@log, "w"])
    refute Process.wait2(pid).last.success?
    assert_includes File.read(@log), "usage: bin/launcher [--check]"
  end

  # a TRUSTED repo (the launcher's git init): the trust wait shares the start clock — an instant exit is refused as
  # fast as for any repo, never after the trust wait's 15 s, and the error names the true elapsed seconds
  def test_a_trusted_repo_whose_command_exits_at_once_is_refused_fast_with_the_true_elapsed
    ask("op" => "create", "root" => "/projects", "name" => "tgone", "url" => "")
    File.write(@refuse, "")
    # the trust wait (15 s) ended on the bare shell: refused on the exit, never on the trust wait's end
    r = assert_refused_at_once("by_tgone_s") { launch("tgone") }
    refute_match(/trust/i, r["error"])
    refute_includes tmux_calls, "Enter", "nothing answered on a pane that is a bare shell"
  end

  # a TRUSTED repo whose wrapper works longer than the trust wait, then starts claude: its prompt answered, up, kept
  def test_a_trusted_repo_with_a_slow_wrapper_is_ok
    ask("op" => "create", "root" => "/projects", "name" => "tslow", "url" => "")
    File.write(@pane,
"sleep 13; exec #{@bin}/claude -c 'sleep 300; :' --mcp-config \"$3\" --plugin-dir \"$2\" --remote-control \"$1\"\n")
    r = Elapsed.at_least(12, "the wrapper's 13 s were waited out") { launch("tslow") }
    assert_equal [true, "accepted", "on", "by_tslow_s"], r.values_at("ok", "trust", "remote_control", "remote_control_name"),
                 r.inspect
    refute_includes tmux_calls, "kill-session"
  end
end
