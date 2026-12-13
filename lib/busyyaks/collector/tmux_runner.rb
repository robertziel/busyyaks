# frozen_string_literal: true

require_relative "../clock"
require_relative "tmux"

module Busyyaks
  module Collector
    # The wait on one tmux call within `seconds` (agents.collector.tmux_timeout_seconds), for Collector::Tmux's runner:
    # the call's process group is killed whole at the deadline → the timed-out error (that request's answer), never a
    # hung read or a waiter left parked. Stdlib only (bin/collector is a host program).
    #
    # The deadline is decided by Busyyaks::Clock alone: the waits below are short slices, and after each one
    # the Clock says whether the deadline has passed. A real-time timeout on the wait itself would kill an ordinary
    # call that a stalled host delayed, and no test could stand the deadline still. A hung call is therefore noticed up
    # to SLICE_S after its deadline.
    module TmuxRunner
      SLICE_S = 0.1

      module_function

      # The pipes and waiter thread of a tmux child already spawned (bin/collector's runner: Open3.popen3 in its own
      # process group — no code under lib/ spawns, test/unit/no_git_spawn_test.rb) → [out, err, ok]; one still running
      # at the deadline (`seconds` after `started`, a Clock.monotonic value) → killed, err = Tmux.timed_out(seconds)
      def collect(pipes, waiter, stdin, started, seconds)
        i, o, e = pipes
        deadline = started + seconds
        write_stdin(i, stdin)
        bufs = { o => String.new(encoding: Encoding::BINARY), e => String.new(encoding: Encoding::BINARY) }
        unless drain([o, e], bufs, deadline) && finished?(waiter, deadline)
          kill(waiter)
          return ["", Tmux.timed_out(seconds), false]
        end
        # tmux writes UTF-8 (a pane's ❯, its box drawing): the bytes as read, as the text they are
        [bufs[o].force_encoding(Encoding::UTF_8), bufs[e].force_encoding(Encoding::UTF_8), waiter.value.success?]
      end

      def write_stdin(io, stdin)
        io.write(stdin.to_s)
      rescue Errno::EPIPE
        nil # it read no stdin: its answer says why
      ensure
        io.close
      end

      # reads both pipes to EOF → true; the deadline passed first → false
      def drain(outs, bufs, deadline)
        until outs.empty?
          return false if Clock.monotonic >= deadline

          IO.select(outs, nil, nil, SLICE_S)&.first&.each do |io|
            chunk = io.read_nonblock(65_536, exception: false)
            next if chunk == :wait_readable

            chunk.nil? ? outs.delete(io) : bufs[io] << chunk
          end
        end
        true
      end

      # the process ended → true; the deadline passed first → false
      def finished?(thread, deadline)
        until thread.join(SLICE_S)
          return false if Clock.monotonic >= deadline
        end
        true
      end

      def kill(thread)
        Process.kill("KILL", -thread.pid)
      rescue Errno::ESRCH
        nil
      end
    end
  end
end
