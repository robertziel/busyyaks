# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/launcher_case"
require_relative "../../lib/busyyaks/sandbox"

# launch.sandbox coi on the real bin/launcher (a stub tmux, a stub coi): the pane runs bin/sandbox-run on the
# session's stage, the stage holds the session's coi config and plan, a launcher that cannot run in a box is refused
# before anything starts, and a box whose session is gone is killed. What runs in the box is test/unit/sandbox*_test.rb.
class LauncherSandboxTest < Minitest::Test
  include LauncherCase

  BOX = { "kind" => "coi", "coi" => "coi", "incus" => "incus", "incus_project" => "agents",
          "profile" => "busyyaks", }.freeze

  def setup
    super
    @coi_log = File.join(@base, "coi.log")
    @boxes = File.join(@base, "boxes.json")
    File.write(@boxes, "[]")
    stub("coi", <<~SH)
      echo "$*" >> #{@coi_log}
      echo "$1 $COI_CONTAINER_PREFIX $COI_CONFIG" >> #{@coi_log}.env
      case "$1 $2" in
        "container list") cat #{@boxes} ;;
      esac
      exit 0
    SH
    restart(START_SECONDS, sandbox: BOX)
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
  end

  def started = Shellwords.split(File.read(File.join(@base, "command")).chomp.delete_suffix("; exec bash"))
  def stage(session) = File.join(@base, "state/skills", session)
  def box = Busyyaks::Sandbox.parse!(BOX)

  def test_the_pane_runs_sandbox_run_on_the_stage_around_the_agent
    r = launch("fresh")
    assert r["ok"], r.inspect
    argv = started
    s = stage("by_fresh_s")
    sep = argv.index("--")
    # how this install runs a host program (Home.command): the checkout's Ruby on bin/sandbox-run, or the binary
    program = HostProgram.binary ? [HostProgram.binary, "sandbox-run"] : [RbConfig.ruby, File.join(@co, "bin/sandbox-run")]
    assert_equal [*program, s], argv[0...sep]
    assert_equal "claude", argv[sep + 1]
    assert_equal ["--remote-control", "by_fresh_s"], argv.last(2)
    plan = JSON.parse(File.read(File.join(s, "sandbox.json")))
    assert_equal [BOX, "by_fresh_s", File.join(@projects, "fresh"), { "host" => "127.0.0.1", "port" => 8081 }],
                 plan.values_at("sandbox", "session", "dir", "mcp")
    assert_includes File.read(File.join(s, "coi.toml")), %(session_name = "by_fresh_s")
  end

  # an `incus exec` carries claude's whole argv into the box: a pane where only that wrapper runs (claude never came
  # up in the box) must not pass the start check (measured on a real coi box)
  def test_a_wrapper_with_claudes_argv_and_no_claude_in_the_box_does_not_start
    restart(4, sandbox: BOX)
    ask("op" => "create", "root" => "/projects", "name" => "boxed", "url" => "")
    FileUtils.cp(Open3.capture2("sh", "-c", "command -v bash").first.strip, File.join(@base, "incus"))
    File.write(@pane, %(exec #{@base}/incus -c 'sleep 30; :' exec by-1a2b3c4d-1 --cwd /projects/boxed -- claude ) +
                      %(--mcp-config "$3" --plugin-dir "$2" --remote-control "$1"\n))
    r = Elapsed.at_least(4, "launch.start_seconds 4 waited out") { launch("boxed") }
    assert_equal [false, 422], r.values_at("ok", "status"), r.inspect
    assert_match(/\Aby_boxed_s did not start: no claude --remote-control by_boxed_s after/, r["error"])
  end

  # claude up in the box but without one of busyyaks's flags, the exec beside it carrying both: the board's and the
  # skills' checks read claude, never the wrapper's argv
  def test_the_board_and_skills_checks_never_read_the_wrappers_flags
    restart(4, sandbox: BOX)
    FileUtils.cp(Open3.capture2("sh", "-c", "command -v bash").first.strip, File.join(@base, "incus"))
    { "board" => [%(--plugin-dir "$2" --remote-control "$1"), /the agent runs without the board's MCP: no --mcp-config /],
      "skills" => [%(--mcp-config "$3" --remote-control "$1"), /the agent runs without its skills: no --plugin-dir /], }
      .each do |name, (claude_flags, refused)|
        ask("op" => "create", "root" => "/projects", "name" => name, "url" => "")
        File.write(@pane, %(#{@bin}/claude -c 'sleep 30; :' #{claude_flags} &\n) +
                          %(exec #{@base}/incus -c 'sleep 30; :' exec by-1a2b3c4d-1 --cwd /projects/#{name} -- claude ) +
                          %(--mcp-config "$3" --plugin-dir "$2" --remote-control "$1"\n))
        r = launch(name)
        assert_equal [false, 422], r.values_at("ok", "status"), "#{name}: #{r.inspect}"
        assert_match(refused, r["error"], name)
      end
  end

  def test_a_shell_function_launcher_is_refused_before_anything_starts
    File.write(@tmux_log, "")
    r = ask("op" => "launch", "path" => "/projects/fresh", "session" => "by_fresh_s", "type" => "lead",
            "launcher" => "localclaude", "lead_key" => LEAD_KEY, "settings" => { "id" => 1, "doc" => AGENTS },
            "vars" => { "slug" => "fresh", "session" => "by_fresh_s", "agent" => "a", "type" => "lead", "cards" => "-" })
    assert_equal [false, 400], r.values_at("ok", "status"), r.inspect
    assert_match(/launcher localclaude: a via_shell launcher runs a function of the host's shell profile/, r["error"])
    refute_includes tmux_calls, "new-session"
    refute File.exist?(stage("by_fresh_s"))
  end

  def test_a_kind_the_box_cannot_check_is_refused_before_anything_starts
    File.write(@tmux_log, "")
    r = ask("op" => "launch", "path" => "/projects/fresh", "session" => "by_fresh_s", "type" => "lead",
            "launcher" => "hermes", "lead_key" => LEAD_KEY,
            "settings" => { "id" => 1, "doc" => hermes_doc(%w[lead worker team]) },
            "vars" => { "slug" => "fresh", "session" => "by_fresh_s", "agent" => "a", "type" => "lead", "cards" => "-" })
    assert_equal [false, 400], r.values_at("ok", "status"), r.inspect
    assert_match(/hermes sessions cannot run in the coi sandbox yet/, r["error"])
    refute_includes tmux_calls, "new-session"
  end

  # the sweep at each launch, before the session starts: every busyyaks box (by-…) of a session tmux does not list is
  # killed — a gone session's, and a leftover of the launching session's own name (coi would refuse to start its box
  # on a name already running); a container that is not busyyaks's is left
  def test_a_box_whose_session_is_gone_is_killed_at_the_next_launch
    gone = box.container("by_gone_s")
    leftover = box.container("by_fresh_s")
    live = box.container("by_other")
    File.write(@boxes, JSON.generate([{ "name" => gone }, { "name" => leftover }, { "name" => live },
                                      { "name" => "coi-12345678-1" },]))
    File.write(File.join(@base, "ls"), "by_other\n") # tmux lists by_other only
    File.write(@coi_log, "")
    assert launch("fresh")["ok"]
    assert_equal ["container list --format json", "kill --force #{gone}", "kill --force #{leftover}"],
                 File.readlines(@coi_log, chomp: true)
    assert_includes File.read(@log), "box sweep (launch by_fresh_s): #{gone} killed"
  end

  # coi lists and kills in the configured Incus project (launch.sandbox.incus_project), never only in its default one:
  # every sweep call runs with the launcher's coi layer and busyyaks's container prefix
  def test_the_sweep_runs_coi_in_the_configured_incus_project
    File.write(@boxes, JSON.generate([{ "name" => box.container("by_gone_s") }]))
    File.write(File.join(@base, "ls"), "")
    File.write("#{@coi_log}.env", "")
    assert launch("fresh")["ok"]
    calls = File.readlines("#{@coi_log}.env", chomp: true).map(&:split)
    assert_equal [%w[container by-], %w[kill by-]], calls.map { _1.first(2) }
    calls.each { assert_equal %([incus]\nproject = "agents"\n), File.read(_1[2]) }
  end
end
