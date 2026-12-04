# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "json"
require_relative "../support/wait"
require_relative "../support/host_program"
require_relative "../../lib/busyyaks/sandbox"

# bin/sandbox-run as the pane runs it, with a stub coi and incus on PATH: the holder up with the session's coi config,
# the MCP device added, the agent run through `coi container exec` with its exit status passed on, and the holder
# stopped when the agent exits or the pane is killed (tmux: SIGHUP).
class SandboxRunProcessTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  BOX = { "kind" => "coi", "coi" => "coi", "incus" => "incus", "incus_project" => "default",
          "profile" => "busyyaks", }.freeze

  def setup
    @base = Dir.mktmpdir("sandbox-run")
    @bin = File.join(@base, "bin")
    @stage = File.join(@base, "stage")
    @log = File.join(@base, "calls.log")
    FileUtils.mkdir_p([@bin, @stage])
    Busyyaks::Sandbox.parse!(BOX).stage!(@stage, session: "by_app", dir: @base, mcp: { host: "127.0.0.1", port: 8081 })
    stub("coi", <<~SH)
      case "$1 $2" in
        "run --profile")
          echo "holder $* COI_CONFIG=$COI_CONFIG COI_CONTAINER_PREFIX=$COI_CONTAINER_PREFIX" >> #{@log}
          trap 'echo holder stopped >> #{@log}; exit 0' TERM
          while :; do sleep 1; done ;;
        "container running") exit 0 ;;
        "container exec") echo "exec $*" >> #{@log}; while [ "$1" != -- ]; do shift; done; shift; exec "$@" ;;
      esac
    SH
    stub("incus", "echo \"incus $*\" >> #{@log}")
  end

  # the pane's group (the agent a killed pane left, as tmux's SIGHUP would end it), then the files
  def teardown
    begin
      Process.kill("TERM", -@pid) if @pid
    rescue Errno::ESRCH
      nil
    end
    FileUtils.rm_rf(@base)
  end

  def stub(name, body)
    File.write(File.join(@bin, name), "#!/bin/sh\n#{body}")
    File.chmod(0o755, File.join(@bin, name))
  end

  def start(*agent)
    env = { "PATH" => "#{@bin}:#{ENV.fetch('PATH')}" }
    @pid = Process.spawn(*HostProgram.command(env, ROOT, "sandbox-run", @stage, "--", *agent, base: @base),
                         %i[out err] => [File.join(@base, "out"), "w"], pgroup: true)
  end

  def calls = File.exist?(@log) ? File.readlines(@log, chomp: true) : []

  def test_the_box_runs_the_agent_and_is_stopped_when_it_exits
    start("sh", "-c", "exit 7")
    _, st = Wait.for("sandbox-run to exit", seconds: 60) { Process.waitpid2(@pid, Process::WNOHANG) }
    @pid = nil
    assert_equal 7, st.exitstatus
    box = Busyyaks::Sandbox.parse!(BOX)
    ctr = box.container("by_app")
    assert_equal ["holder run --profile busyyaks --workspace #{@base} --slot 1 -- sleep infinity " \
                  "COI_CONFIG=#{@stage}/coi.toml COI_CONTAINER_PREFIX=by-",
                  "incus --project default config device add #{ctr} busyyaks-mcp proxy listen=tcp:127.0.0.1:8081 " \
                  "connect=tcp:127.0.0.1:8081 bind=container",
                  "exec container exec -t #{ctr} --user 1000 --group 1000 --cwd #{@base} -- sh -c exit 7",
                  "holder stopped",], calls
  end

  def test_an_agent_killed_by_a_signal_is_128_plus_it_and_coi_s_output_is_kept_private
    start("sh", "-c", "kill -9 $$")
    _, st = Wait.for("sandbox-run to exit", seconds: 60) { Process.waitpid2(@pid, Process::WNOHANG) }
    @pid = nil
    assert_equal 128 + 9, st.exitstatus
    assert_equal 0o600, File.stat(File.join(@stage, "coi.log")).mode & 0o777
  end

  def test_a_killed_pane_stops_the_box
    up = File.join(@base, "up")
    start("sh", "-c", "touch #{up}; while :; do sleep 1; done")
    Wait.for("the agent to run", seconds: 60) { File.exist?(up) }
    Process.kill("HUP", @pid)
    _, st = Wait.for("sandbox-run to exit", seconds: 120) { Process.waitpid2(@pid, Process::WNOHANG) }
    assert_equal 129, st.exitstatus
    assert_equal "holder stopped", calls.last
  end

  def test_a_stage_without_a_plan_is_refused
    FileUtils.rm(File.join(@stage, "sandbox.json"))
    start("true")
    _, st = Wait.for("sandbox-run to exit", seconds: 60) { Process.waitpid2(@pid, Process::WNOHANG) }
    @pid = nil
    assert_equal 1, st.exitstatus
    assert_match(/busyyaks sandbox: .*sandbox.json/, File.read(File.join(@base, "out")))
    assert_empty calls
  end
end
