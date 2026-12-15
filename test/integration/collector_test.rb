# frozen_string_literal: true

require "minitest/autorun"
require "time"
require_relative "../support/collector_sandbox"

# The contract (card #479): bin/collector writes the snapshot and serves the read socket; bin/launcher — the real one,
# unchanged — reads them. Both run as processes in a sandbox checkout, on the REAL /proc (the agent is a copy of bash
# named claude, so its comm is `claude`) and a stub tmux that answers list-panes with that process's pane and records
# every input. Asserted through the launcher's own ops:
#   - `agents`: the session with its pane, the engine label, the Claude Code record's status / title, its screen state;
#   - `notify`: the launcher's ping reaches the pane as ONE bracketed paste of the text through stdin, then Enter;
#   - `agent_tasks`: refused with the collector's reason.
class CollectorContractTest < Minitest::Test
  include CollectorSandbox

  def setup = sandbox_up!
  def teardown = sandbox_down!

  def test_the_launcher_reads_what_the_collector_writes
    assert_equal 0o700, File.stat(@coll).mode & 0o777
    assert_equal [0o600, 0o600], [File.stat(File.join(@coll, "sessions.json")).mode & 0o777,
                                  File.stat(File.join(@coll, "read.sock")).mode & 0o777,]
    r = launcher("op" => "agents")
    assert_equal [true, 5, nil], r.values_at("ok", "interval_s", "collector_error"), r.inspect
    s = r["sessions"].first
    assert_equal ["by_app_lead", "default", 1], s.values_at("name", "socket", "windows"), s.inspect
    pane = s["panes"].first
    assert_equal ["0.0", "claude", "Claude", "idle", "app-7", 1_700_000_000.0, "/projects/app"],
                 pane.values_at("target", "engine", "engine_label", "status", "title", "status_at", "project_path")
    assert_equal "idle", pane.dig("screen", "state"), pane["screen"].inspect
    assert_equal "busyyaks's collector does not count subagents", pane.dig("unknown", "subagents_running")
    desk = r["sessions"].find { |x| x["name"] == "by_desk" }["panes"].first
    assert_equal ["hermes", "Hermes", nil], desk.values_at("engine", "engine_label", "status")
    refute desk["screen"].key?("error"), desk["screen"].inspect
  end

  # the running subagents the real bin/launcher reads off a pane's subagent panel (a frame captured from a real
  # pane, text replaced) ride in its screen verdict, the snapshot every live answer is built from
  def test_the_launcher_reads_the_running_subagents_off_the_panel
    FileUtils.cp(File.expand_path("../fixtures/screens/claude_subagents_panel.txt", __dir__), File.join(@base, "screen"))
    act = nil
    Wait.for(-> { "a working screen with its subagents: #{act.inspect}" }, seconds: BOOT_SECONDS) do
      pane = launcher("op" => "agents")["sessions"].find { |x| x["name"] == "by_app_lead" }&.dig("panes", 0)
      act = pane&.dig("screen", "activity")
      act&.fetch("agents", nil)
    end
    assert_equal [["qa-12", "QA agent for card 12 PR 12", 290, "↓ 77.4k"],
                  ["general-purpose", "Waiting on flake test results", 3723, "↓ 57.8k"],],
                 act["agents"].map { |a| a.values_at("name", "description", "elapsed_s", "tokens") }
  end

  # a turn that ended while its subagent runs draws only the prompt box and the panel (a frame captured from a
  # real pane, text replaced): the screen says idle, and its subagents still ride in the verdict
  def test_an_idle_screen_waiting_on_its_subagents_still_names_them
    FileUtils.cp(File.expand_path("../fixtures/screens/claude_subagents_waiting.txt", __dir__), File.join(@base, "screen"))
    screen = nil
    Wait.for(-> { "an idle screen with its subagents: #{screen.inspect}" }, seconds: BOOT_SECONDS) do
      pane = launcher("op" => "agents")["sessions"].find { |x| x["name"] == "by_app_lead" }&.dig("panes", 0)
      screen = pane&.dig("screen")
      screen&.dig("activity", "agents")
    end
    assert_equal %w[idle subagents], [screen["state"], screen.dig("activity", "phase")]
    assert_equal [["reviewer-12", "Reviewer card 12", 517, "↓ 101.2k"]],
                 screen.dig("activity", "agents").map { |a| a.values_at("name", "description", "elapsed_s", "tokens") }
  end

  # a comment's run, read by the real bin/collector off a transcript in agents.collector.transcripts, is what
  # the launcher's comment_metrics op answers (the notifier sets it on the comment)
  def test_the_launcher_answers_each_comments_run_the_collector_read
    dir = File.join(@coll, "transcripts", "-projects-app")
    FileUtils.mkdir_p(dir)
    t = ->(s) { Time.at(1_700_000_000 + s).utc.iso8601 }
    lines = [{ type: "user", timestamp: t[0], message: { content: "go" } },
             { type: "assistant", timestamp: t[1], message: {
               id: "m1", model: "m-big", content: [{ type: "tool_use", id: "t1", name: "mcp__busyyaks__kanban_comment",
                                                    input: { id: 7, author: "w" }, }],
               usage: { input_tokens: 3, output_tokens: 40, cache_read_input_tokens: 900, cache_creation_input_tokens: 0 },
             }, },
             { type: "user", timestamp: t[4], message: { content: [{ type: "tool_result", tool_use_id: "t1",
                                                                       content: '{"id": 4242, "delivered": "none"}', }] }, },]
    File.write(File.join(dir, "s.jsonl"), lines.map { JSON.generate(_1) }.join("\n") << "\n")
    r = nil
    Wait.for(-> { "the collector's next snapshot with comment 4242: #{r.inspect}" }, seconds: BOOT_SECONDS) do
      r = launcher("op" => "comment_metrics")
      r["ok"] && r["metrics"].key?("4242")
    end
    assert_equal({ "model" => "m-big", "input_tokens" => 3, "output_tokens" => 40, "cache_read_tokens" => 900,
                   "cache_write_tokens" => 0, "duration_ms" => 4000, "tool_calls" => 1, "cost_usd" => nil,
                   "card_id" => 7, "author" => "w", },
                 r["metrics"]["4242"])
  end

  # the operator, 2026-11-24: "It must not appear in working agents if it's not run by busyyaks" and "busyyaks should
  # not be related to a session started from the terminal in any way" — a claude started by hand is never read by the
  # collector (not its process, its screen or its facts), never an agent, never typed into
  def test_a_session_started_from_the_terminal_is_never_read_listed_or_typed_into
    assert_equal %w[by_app_lead by_desk], launcher("op" => "agents")["sessions"].map { |x| x["name"] }.sort
    snap = JSON.parse(File.read(File.join(@coll, "sessions.json")))
    assert_equal %w[by_app_lead by_desk], snap["sessions"].map { |x| x["name"] }.sort, "the collector never reads it"
    r = launcher("op" => "notify", "session" => "hand", "socket" => "default", "text" => "hello")
    assert_equal [false, true], r.values_at("ok", "unsupported"), r.inspect
    assert_match(/not a session busyyaks started/, r["error"])
    refute File.exist?(File.join(@base, "inputs")), "no tmux input"
    # the sessions op itself never names it: a hand-run session never leaves this host
    refute_includes launcher("op" => "sessions")["sessions"].map { |x| x["name"] }, "hand"
  end

  # a session started by hand that is NAMED like busyyaks's (`by_…`) but was not launched by it: no record of its pane →
  # still never an agent, never typed into
  def test_a_by_named_session_busyyaks_did_not_launch_is_never_touched
    FileUtils.rm_rf(File.join(@base, "state/skills/by_desk"))
    assert_equal ["by_app_lead"], launcher("op" => "agents")["sessions"].map { |x| x["name"] }
    r = launcher("op" => "notify", "session" => "by_desk", "socket" => "default", "text" => "hello")
    assert_equal [false, true], r.values_at("ok", "unsupported"), r.inspect
    assert_match(/not a session busyyaks started/, r["error"])
    # and Stop never kills it: its name alone is no proof
    r = launcher("op" => "stop", "path" => "/projects/app", "sessions" => %w[by_desk])
    assert_equal [{ "name" => "by_desk", "stopped" => false, "reason" => "not started by busyyaks" }], r["results"]
    refute_match(/kill-session/, File.read(File.join(@base, "tmux.log")))
  end

  # The operator: busyyaks "should not be related in any way" to a session started from the terminal — every op that
  # acts on a named session refuses one busyyaks did not start (no stop, no dialog read, no key press, no git read, no
  # subagent read), and changes nothing
  def test_no_op_acts_on_a_session_busyyaks_did_not_start
    refusals = {
      "dialog" => { "op" => "dialog", "session" => "hand" },
      "answer" => { "op" => "answer", "session" => "hand", "key" => "1" },
      "git" => { "op" => "git", "session" => "hand" },
      "agent_tasks" => { "op" => "agent_tasks", "session" => "hand", "socket" => "default" },
    }
    refusals.each do |op, req|
      r = launcher(req)
      refute r["ok"], "#{op}: #{r.inspect}"
      assert_match(/not a session busyyaks started/, r["error"], op)
    end
    r = launcher("op" => "stop", "path" => "/projects/app", "sessions" => %w[hand nobody])
    assert_equal [{ "name" => "hand", "stopped" => false, "reason" => "not started by busyyaks" },
                  { "name" => "nobody", "stopped" => false, "reason" => "not running" },], r["results"],
                 "a hand-run session is said as such (never \"not running\"), and never stopped"
    refute File.exist?(File.join(@base, "inputs")), "no key was pressed"
    refute_match(/send-keys|kill-session/, File.read(File.join(@base, "tmux.log")))
  end

  # a `by_` session with a stage whose record names ANOTHER process (the name reused after busyyaks's own session ended,
  # by a session started by hand): not busyyaks's — never listed, never typed into
  def test_a_record_of_another_process_is_no_proof
    rec = File.join(@base, "state/skills/by_desk/launched.json")
    File.write(rec, JSON.generate(JSON.parse(File.read(rec)).merge("start_ticks" => 1)))
    assert_equal ["by_app_lead"], launcher("op" => "agents")["sessions"].map { |x| x["name"] }
    r = launcher("op" => "notify", "session" => "by_desk", "socket" => "default", "text" => "hello")
    assert_equal [false, true], r.values_at("ok", "unsupported"), r.inspect
  end

  # Hermes busyyaks launched but not in queue mode (no hermes-board record): nothing typed into it
  def test_nothing_is_typed_into_hermes
    r = launcher("op" => "notify", "session" => "by_desk", "socket" => "default", "text" => "hello")
    assert_equal [false, true, "cannot type into hermes (family hermes: not launched by busyyaks in queue mode)"],
r.values_at("ok", "unsupported", "error")
    refute File.exist?(File.join(@base, "inputs")), "no tmux input"
  end

  def test_a_ping_is_pasted_through_the_collector
    r = launcher("op" => "notify", "session" => "by_app_lead", "socket" => "default", "text" => "card #5: $(id)\nsecond line")
    assert_equal({ "ok" => true }, r)
    assert_equal "card #5: $(id)\nsecond line", File.read(File.join(@base, "pasted"))
    inputs = File.readlines(File.join(@base, "inputs"), chomp: true)
    assert_equal 3, inputs.size, inputs.inspect
    assert_match(/\Aload -S \S+ load-buffer -b busyyaks-collector-\d+-\d+ -\z/, inputs[0])
    assert_match(/\Apaste-buffer -S \S+ paste-buffer -p -d -b busyyaks-collector-\S+ -t %7\z/, inputs[1])
    assert_match(/\Asend-keys -S \S+ send-keys -t %7 Enter\z/, inputs[2])
    assert_match(/send \d+ chars → by_app_lead \(%7\)/, File.read(File.join(@base, "collector.log")))
  end

  # a collector that takes the connection and never answers (stopped): the launcher refuses by name at
  # answer_timeout_seconds, never parks
  def test_a_silent_collector_is_refused_by_name
    Process.kill("STOP", @collector)
    # kill returns before every thread has stopped (each stops on its way back to user space): ask only once all have
    Wait.for(-> { "every thread of the collector #{@collector} stopped" }, seconds: BOOT_SECONDS) do
      Dir.glob("/proc/#{@collector}/task/*/stat").all? { |f| File.read(f).then { |st| st[(st.rindex(")") + 2)] } == "T" }
    end
    r = launcher("op" => "agent_tasks", "session" => "by_app_lead", "socket" => "default")
    sock = File.join(@coll, "read.sock")
    assert_equal [false, "agent-session collector #{sock} did not answer within 9s", 503], r.values_at("ok", "error", "status")
  ensure
    Process.kill("CONT", @collector)
  end

  # one collector per dir: a second one is refused before it touches the live socket, which still answers
  def test_a_second_collector_is_refused
    log = File.join(@base, "second.log")
    pid = Process.spawn(*HostProgram.command(@env, @co, "collector", base: @base), %i[out err] => [log, "w"])
    _, st = Process.wait2(pid)
    refute st.success?
    assert_match(/another collector runs at #{Regexp.escape(@coll)} \(.*collector.lock is locked\): stop it first/,
File.read(log))
    answer = UNIXSocket.open(File.join(@coll, "read.sock")) do |s|
      s.puts('{"op":"ping"}')
      JSON.parse(s.gets)
    end
    assert_equal({ "ok" => true, "collector" => "busyyaks" }, answer)
  end

  # a snapshot whose tmux walk failed leaves the session out: unknown, so the ping waits (retry) — never "not running"
  # (public review round 1)
  def test_a_session_missing_from_a_failed_snapshot_is_retried_not_gone
    FileUtils.touch(File.join(@base, "fail-list"))
    snap = File.join(@coll, "sessions.json")
    Wait.for(-> { "a snapshot with the tmux error" }, seconds: BOOT_SECONDS, every: 0.2) do
      JSON.parse(File.read(snap))["error"].to_s.include?("server exited unexpectedly")
    rescue JSON::ParserError
      false
    end
    r = launcher("op" => "notify", "session" => "by_app_lead", "socket" => "default", "text" => "x")
    assert_equal [false, true, nil], r.values_at("ok", "retry", "gone"), r.inspect
    # tmux unreadable: busyyaks cannot even tell the session is its own — retried, never "gone"
    assert_match(/\Atmux unreadable: cannot tell whether by_app_lead is busyyaks's\z/, r["error"])
    refute File.exist?(File.join(@base, "inputs")), "nothing typed"
  end

  def test_agent_tasks_say_the_collector_reads_none
    r = launcher("op" => "agent_tasks", "session" => "by_app_lead", "socket" => "default")
    assert_equal [false, "busyyaks's collector reads no subagents, workflows or background tasks", 404],
                 r.values_at("ok", "error", "status")
  end

  # Clear idle: this collector counts no subagents (null), so only the agent's own record saying idle makes a session a
  # candidate — the Hermes pane (no status, quiet for years, subagents unknown) is never one (card #479 round 1)
  def test_clear_idle_never_reads_unknown_subagents_as_none
    r = launcher("op" => "reap_preview")
    assert r["ok"], r.inspect
    assert_equal [%w[by_app_lead idle]], r["candidates"].map { |c| c.values_at("name", "reason") }
  end

  # U9, the operator: "a ping that arrives while a session is still starting is delivered later, never lost". The real
  # bin/launcher, a launch held at `tmux new-session` (the test holds it, not the clock): a `notify` for that session
  # answers retry "still starting" — the notifier keeps the ping — and types nothing; once the start has ended (here
  # refused: the sandbox starts nothing), the same ping is `gone`, never `unsupported` (a session busyyaks did not start)
  def test_a_ping_that_arrives_while_a_session_is_still_starting_is_retried_never_lost
    FileUtils.touch(File.join(@base, "hold-start"))
    start = Thread.new { plain_launch("by_app") }
    Wait.for(-> { "the launch at tmux new-session: #{File.read(File.join(@base, 'launcher.log'))}" },
             seconds: BOOT_SECONDS) do
      flunk "the launch ended before its start: #{start.value.inspect}" unless start.alive?
      File.exist?(File.join(@base, "starting"))
    end
    r = launcher("op" => "notify", "session" => "by_app", "socket" => "default", "text" => "assigned: card #5")
    assert_equal [false, true, "session by_app is still starting"], r.values_at("ok", "retry", "error"), r.inspect
    refute r.key?("gone") || r.key?("unsupported"), "never dropped while it starts"
    refute File.exist?(File.join(@base, "inputs")), "nothing typed into a session that is starting"
    assert start.alive?, "the launch is still in flight"
    FileUtils.rm(File.join(@base, "hold-start"))
    done = Wait.join(start, "the held launch's answer", seconds: BOOT_SECONDS).value
    assert_equal [false, "RuntimeError: tmux failed: the sandbox starts no session"], done.values_at("ok", "error"),
                 done.inspect
    r = launcher("op" => "notify", "session" => "by_app", "socket" => "default", "text" => "assigned: card #5")
    assert_equal [false, true, "session by_app is not running"], r.values_at("ok", "gone", "error"), r.inspect
    refute File.exist?(File.join(@base, "inputs"))
  end
end

# the tokens a busyyaks session's Claude Code spent, read by the real bin/collector off its transcript (the
# session id its record names; a hand-started session's transcript is never read): what the launcher's usage op answers.
# The transcripts are there before the collector starts: its usage file is written once a minute, from its first pass.
class CollectorUsageContractTest < Minitest::Test
  include CollectorSandbox

  SID = "24ec2128-9e6a-4d9d-b0b1-3a3e7f2744a4" # the record of by_app_lead's claude (collector_sandbox.rb)

  def setup = sandbox_up! { seed }
  def teardown = sandbox_down!

  def seed
    dir = File.join(@coll, "transcripts", "-projects-app")
    FileUtils.mkdir_p(@coll, mode: 0o700) # the collector refuses a dir open to others
    FileUtils.mkdir_p(dir)
    @at = Busyyaks::Clock.epoch - 120
    File.write(File.join(dir, "#{SID}.jsonl"), "#{line('m1')}\n")
    File.write(File.join(dir, "11111111-9e6a-4d9d-b0b1-3a3e7f2744a4.jsonl"), "#{line('m9')}\n") # not busyyaks's
  end

  def line(mid)
    JSON.generate(type: "assistant", timestamp: Time.at(@at).utc.iso8601,
                  message: { id: mid, model: "m-big", content: [],
                             usage: { input_tokens: 3, output_tokens: 40, cache_read_input_tokens: 900,
                                      cache_creation_input_tokens: 7, }, })
  end

  def test_the_launcher_answers_the_usage_the_collector_read_for_a_busyyaks_session
    r = nil
    Wait.for(-> { "the collector's usage file with the session's row: #{r.inspect}" }, seconds: BOOT_SECONDS) do
      r = launcher("op" => "usage", "since" => 0)
      r["ok"] && r["rows"].any?
    end
    assert_equal 1, r["rows"].size, r.inspect
    assert_equal [SID, "", "m-big", 3, 40, 900, 7, 1, "by_app_lead", "default"],
                 r["rows"].first.values_at("session_id", "agent_id", "model", "input", "output", "cache_read", "cache_write",
                                           "messages", "session", "socket")
    assert_empty launcher("op" => "usage", "since" => @at + 5)["rows"], "since cuts what ended before it"
    assert_equal [false, 400], launcher("op" => "usage", "since" => "x").values_at("ok", "status")
    assert_equal 0o600, File.stat(File.join(@coll, "usage.json")).mode & 0o777
  end
end

# The collector's tmux deadline on a driven clock (sandbox_up!(clock: :driven)): it passes only when the test
# says the call it hung has hung, so a host that stalls an ordinary call for any time cannot make it fire. The clock is a
# preload file (RUBYOPT=-r), so the packaged binary (scripts/ci/test.sh binary) runs on it as the checkout's Ruby does.
class CollectorDrivenClockTest < Minitest::Test
  include CollectorSandbox

  def setup = sandbox_up!(clock: :driven)
  def teardown = sandbox_down!

  # this collector's `sleep 3001` children (the hung tmux calls; the flake stage runs copies of this file side by side)
  def hung_children
    Dir.glob("/proc/[0-9]*").select do |d|
      stat = File.read("#{d}/stat")
      stat[(stat.rindex(")") + 2)..].split[1].to_i == @collector && File.read("#{d}/cmdline") == "sleep\0" "3001\0"
    rescue SystemCallError
      false
    end
  end

  # the deadline passing also kills the snapshot's own ordinary tmux call if one is in flight: that snapshot says so
  # (its `error`), and a send into a session missing from it is retried — so each notify waits for a snapshot with none
  def good_snapshot!
    Wait.for("a snapshot without an error", seconds: BOOT_SECONDS, every: 0.2) do
      JSON.parse(File.read(File.join(@coll, "sessions.json")))["error"].nil?
    rescue JSON::ParserError
      false
    end
  end

  # a notify that hangs in tmux: sent from a thread, then the clock jumps past the deadline once the hung child exists
  def notify_until_its_deadline(text)
    good_snapshot!
    th = Thread.new { launcher("op" => "notify", "session" => "by_app_lead", "socket" => "default", "text" => text) }
    Wait.for("the hung tmux call", seconds: BOOT_SECONDS) { hung_children.any? }
    pass_the_deadline!
    Wait.join(th, "the notify to answer", seconds: BOOT_SECONDS).value
  end

  # an ordinary send-keys that takes 2.5 s (a host stalling it, past the 2 s deadline) is not a hung call: the clock
  # has not passed the deadline, so the send goes through
  def test_a_slow_ordinary_tmux_call_is_not_a_hung_one
    File.write(File.join(@base, "slow-send-keys"), "2.5")
    r = launcher("op" => "notify", "session" => "by_app_lead", "socket" => "default", "text" => "slow")
    assert_equal({ "ok" => true }, r)
    assert_equal "slow", File.read(File.join(@base, "pasted"))
  end

  # review round 1: a hung tmux is killed at agents.collector.tmux_timeout_seconds and that request answers the error;
  # the input lock is released, so the next send goes through. Only the collector's calls hang (theirs carry -S; the
  # launcher's own capture-pane does not)
  def test_a_hung_tmux_is_an_error_answer_never_a_hang
    FileUtils.touch(File.join(@base, "hang-capture"))
    r = notify_until_its_deadline("x")
    assert_equal [false, true], r.values_at("ok", "retry"), r.inspect
    assert_match(/\Acannot read its screen: tmux did not answer within 2s \(agents.collector.tmux_timeout_seconds\): killed\z/,
                 r["error"])
    FileUtils.rm(File.join(@base, "hang-capture"))
    # a paste that hung and was killed may have typed: outcome unknown, ended (`unsupported`), never resent
    FileUtils.touch(File.join(@base, "hang-paste"))
    r = notify_until_its_deadline("x")
    assert_equal [false, true, true], r.values_at("ok", "unsupported", "unconfirmed"), r.inspect
    assert_match(/\Aoutcome unknown, not resent \(it may have been typed\): the paste failed .*tmux did not answer within 2s/,
                 r["error"])
    FileUtils.rm(File.join(@base, "hang-paste"))
    good_snapshot!
    assert_equal({ "ok" => true }, launcher("op" => "notify", "session" => "by_app_lead", "socket" => "default", "text" => "y"))
    hung = hung_children
    assert_empty hung, "the hung tmux calls were killed"
  end
end
