# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "stringio"
require_relative "../../lib/busyyaks/sandbox_run"

# bin/sandbox-run, the pane's program in a coi sandbox: the holder first (coi's full sandbox around a sleep), the
# board's MCP port mapped in once the container runs, the agent in the box, and the holder stopped whatever happens.
# A fake runner: what it is asked is recorded, no process starts.
class SandboxRunTest < Minitest::Test
  S = Busyyaks::Sandbox
  CFG = { "kind" => "coi", "coi" => "coi", "incus" => "incus", "incus_project" => "default",
          "profile" => "busyyaks", }.freeze

  class FakeRunner
    attr_reader :calls
    attr_accessor :running_after, :holder_dies, :device_fails, :exit_status

    def initialize
      @calls = []
      @asked = 0
      @running_after = 0
      @exit_status = 0
    end

    def spawn(env, argv, log:)
      @calls << [:spawn, env, argv, log]
      4242
    end

    def alive?(pid)
      @calls << [:alive?, pid]
      !@holder_dies
    end

    def ok?(env, argv)
      @calls << [:ok?, env, argv]
      (@asked += 1) > @running_after
    end

    def run!(env, argv)
      @calls << [:run!, env, argv]
      raise S::Invalid, "incus: device exists" if @device_fails
    end

    def foreground(env, argv)
      @calls << [:foreground, env, argv]
      @exit_status
    end

    def stop(pid) = @calls << [:stop, pid]
    def pause = @calls << [:pause]
    def kinds = @calls.map(&:first)
  end

  def setup
    @tmp = Dir.mktmpdir("sandbox-run")
    @stage = File.join(@tmp, "by_app")
    FileUtils.mkdir_p(@stage, mode: 0o700)
    @box = S.parse!(CFG)
    @box.stage!(@stage, session: "by_app", dir: "/p/app", mcp: { host: "127.0.0.1", port: 8081 })
    @runner = FakeRunner.new
    @out = StringIO.new
  end

  def teardown = FileUtils.rm_rf(@tmp)

  def run_it(argv = %w[claude --remote-control by_app])
    S::Run.new(S::Plan.read!(@stage), runner: @runner, out: @out).call(argv)
  end

  def test_the_holder_then_the_device_then_the_agent_then_the_holder_stopped
    @runner.running_after = 2
    assert_equal 0, run_it
    assert_equal %i[spawn alive? ok? pause alive? ok? pause alive? ok? run! foreground stop], @runner.kinds
    env = @box.env(@stage)
    assert_equal [:spawn, env, @box.holder("/p/app"), File.join(@stage, "coi.log")], @runner.calls[0]
    assert_equal [:run!, env, @box.device("by_app", { host: "127.0.0.1", port: 8081 })], @runner.calls[-3]
    assert_equal [:foreground, env, @box.enter("by_app", "/p/app", %w[claude --remote-control by_app])],
                 @runner.calls[-2]
    assert_equal [:stop, 4242], @runner.calls[-1]
  end

  def test_the_agents_exit_status_is_the_programs
    @runner.exit_status = 3
    assert_equal 3, run_it
  end

  def test_a_holder_that_exits_before_the_box_runs_fails_with_coi_s_last_lines
    @runner.holder_dies = true
    File.write(File.join(@stage, "coi.log"), "Starting…\nError: incus is not installed\n")
    assert_equal 1, run_it
    assert_equal %i[spawn alive? stop], @runner.kinds
    assert_includes @out.string, "coi exited before the container ran: Starting… · Error: incus is not installed"
  end

  def test_a_device_that_cannot_be_added_stops_the_start_and_the_holder
    @runner.device_fails = true
    assert_equal 1, run_it
    refute_includes @runner.kinds, :foreground
    assert_equal :stop, @runner.kinds.last
    assert_includes @out.string, "the board's MCP could not be mapped into the container: incus: device exists"
  end
end
