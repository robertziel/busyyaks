# frozen_string_literal: true

require_relative "clock"
require_relative "sandbox"

module Busyyaks
  module Sandbox
    # bin/sandbox-run: one session's box, from the pane (Sandbox's steps 2-4). The holder keeps coi's sandbox up for
    # the session's life; the agent runs in it on the pane's terminal; the holder is stopped (coi then deletes the
    # container) when the agent exits, the start fails, or the pane is killed. No wait of its own: bin/launcher's start
    # check (launch.start_seconds) kills a pane whose agent does not come up, which stops the holder here.
    class Run
      LOG = "coi.log"

      def initialize(plan, runner:, out:)
        @plan = plan
        @box = plan.sandbox
        @runner = runner
        @out = out
        @env = @box.env(plan.stage)
      end

      # → the exit status for the pane (the agent's, or 1: the box never ran it)
      def call(argv)
        log = File.join(@plan.stage, LOG)
        holder = @runner.spawn(@env, @box.holder(@plan.dir), log: log)
        begin
          await_box!(holder, log)
          map_mcp!
          @runner.foreground(@env, @box.enter(@plan.session, @plan.dir, argv, @plan.env))
        rescue Invalid => e
          @out.puts("busyyaks sandbox: #{e.message}")
          1
        ensure
          @runner.stop(holder)
        end
      end

      private

      def await_box!(holder, log)
        loop do
          raise Invalid, "coi exited before the container ran: #{tail(log)}" unless @runner.alive?(holder)
          return if @runner.ok?(@env, @box.running(@plan.session))

          @runner.pause
        end
      end

      def map_mcp!
        @runner.run!(@env, @box.device(@plan.session, @plan.mcp))
      rescue Invalid => e
        raise Invalid, "the board's MCP could not be mapped into the container: #{e.message}"
      end

      def tail(log)
        lines = File.readlines(log, chomp: true).map(&:strip).reject(&:empty?).last(4)
        lines.empty? ? "coi printed nothing" : lines.join(" · ")[0, 400]
      rescue SystemCallError
        "no #{LOG}"
      end
    end
  end
end
