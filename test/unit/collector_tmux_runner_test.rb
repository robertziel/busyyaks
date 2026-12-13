# frozen_string_literal: true

require "minitest/autorun"
require "minitest/mock"
require "fileutils"
require "open3"
require "tmpdir"
require_relative "../support/wait"
require_relative "../../lib/busyyaks/collector"

# Collector::TmuxRunner's deadline is decided by Busyyaks::Clock alone. The Clock is stood still or moved by
# the test; the child waits on a fifo the test opens, so no test waits on real time. Standalone (no test_helper): the host
# stage runs it on the oldest host Ruby.
class CollectorTmuxRunnerTest < Minitest::Test
  Runner = Busyyaks::Collector::TmuxRunner

  def setup
    @dir = Dir.mktmpdir("tmux-runner")
    @fifo = File.join(@dir, "go")
    system("mkfifo", @fifo) || flunk("mkfifo")
    @now = 0.0
    @selects = Queue.new
    @joins = Queue.new
  end

  def teardown = FileUtils.rm_rf(@dir)

  # the runner in a thread on the test's clock; every slice (an IO.select of the runner's) is counted
  def run_runner(seconds, child)
    real_select = IO.method(:select)
    counted = lambda { |*a|
      @selects << 1
      real_select.call(*a)
    }
    Thread.new do
      Busyyaks::Clock.stub(:monotonic, -> { @now }) { IO.stub(:select, counted) { spawn_and_collect(child, seconds) } }
    end
  end

  # what bin/collector's runner does around the wait: the child in its own process group, started at the test's clock
  def spawn_and_collect(child, seconds)
    Open3.popen3({ "TMUX" => nil }, "sh", "-c", child, pgroup: true) do |i, o, e, t|
      Runner.collect([i, o, e], count_joins(t), "", @now, seconds)
    end
  end

  # every timed wait for the process to end (a slice of the runner's after both pipes closed) is counted
  def count_joins(waiter)
    joins = @joins
    waiter.define_singleton_method(:join) do |*limit|
      joins << 1 unless limit.empty?
      super(*limit)
    end
    waiter
  end

  def slices(count, of = @selects) = Array.new(count) { Wait.pop(of, "a slice of the runner's wait", seconds: 10) }

  # a child that closed both its pipes and runs on: only the wait for its end can decide
  def piped_out = "exec >&- 2>&-; read -r _ < #{@fifo}; exit 0"

  # a call the host delays: however many slices pass with the clock still, it is not killed, and answers when it ends
  def test_a_slow_call_is_not_killed_while_the_clock_stands_still
    th = run_runner(2, "cat #{@fifo}; echo ok")
    slices(5)
    File.write(@fifo, "released\n")
    assert_equal ["released\nok\n", "", true], Wait.join(th, "the call to end", seconds: 10).value
  end

  # the clock passing the deadline kills a call that never ends: its error, its process group gone
  def test_a_call_still_running_when_the_clock_passes_the_deadline_is_killed
    th = run_runner(2, "cat #{@fifo}; echo ok")
    slices(2)
    @now = 2.0
    out, err, ok = Wait.join(th, "the killed call to return", seconds: 10).value
    assert_equal ["", "tmux did not answer within 2s (agents.collector.tmux_timeout_seconds): killed", false], [out, err, ok]
  end

  def test_a_slow_call_that_closed_its_pipes_is_not_killed_while_the_clock_stands_still
    th = run_runner(2, piped_out)
    slices(5, @joins)
    File.write(@fifo, "released\n")
    assert_equal ["", "", true], Wait.join(th, "the call to end", seconds: 10).value
  end

  def test_a_call_that_closed_its_pipes_and_runs_past_the_deadline_is_killed
    th = run_runner(2, piped_out)
    slices(2, @joins)
    @now = 2.0
    out, err, ok = Wait.join(th, "the killed call to return", seconds: 10).value
    assert_equal ["", "tmux did not answer within 2s (agents.collector.tmux_timeout_seconds): killed", false], [out, err, ok]
  end
end
