# frozen_string_literal: true

require "monitor"
require "time"
require "sequel"
require_relative "clock"

module Busyyaks
  # The MCP call log (card 823): one `mcp_calls` row per request the server answers after auth. What is stored: when,
  # the bearer's scope, the method, the tool name, the outcome, a duration, the card id (an Integer `id` argument of a
  # board tool, 1..2**31-1) and the project (a `project` argument that is a known project's slug), and on a failure the
  # error KIND (the exception class name, or method_not_found). Never an argument value beyond those two, a token, a
  # comment body, a result text or an error message (a message may quote an argument).
  #
  # Growth is bounded by what reaches the server (loopback only, a bearer required) and the hourly retention prune —
  # there is no row cap.
  #
  # Logged: every request answered after auth that is a call (an id), plus a batch (`(batch)`) and an unparsable body
  # (`(parse error)`), both rpc_error. Not logged: a notification (no id: answered 202, nothing to say) and a refused
  # bearer (401, no scope: the Rack error stream has it).
  #
  # Order: the row is written as `started` BEFORE the tool runs; a write that fails stops the call (Failed — nothing ran
  # unrecorded). After the call the row is completed; once the tool ran the client always gets its real response, so a
  # completion or prune that fails is one line on the Rack error stream and the row stays `started` (visible in the API,
  # never a fake ok). Rows older than retention_days go, at most once an hour.
  class McpCallLog
    # config/busyyaks.yml `mcp_calls` is malformed
    class Invalid < StandardError; end

    # the insert failed: the call did NOT run
    class Failed < StandardError; end

    OUTCOMES = %w[started ok tool_error refused rpc_error].freeze
    NAME_CHARS = 100
    PRUNE_EVERY_SECONDS = 3600
    DAY = 86_400

    # config/busyyaks.yml `mcp_calls` ({retention_days: 1..3650}, required) → the days
    def self.retention_days!(raw)
      unless raw.is_a?(Hash) && raw.keys == ["retention_days"]
        raise Invalid, "mcp_calls must be a mapping with exactly retention_days"
      end

      days = raw["retention_days"]
      raise Invalid, "mcp_calls: retention_days must be an integer 1..3650" unless days.is_a?(Integer) && days.between?(1, 3650)

      days
    end

    # the log of a deployment: its db and config/busyyaks.yml's mcp_calls.retention_days (what mcp.ru builds)
    def self.from_config(db, config) = new(db: db, retention_days: config.mcp_calls_retention_days)

    def initialize(db:, retention_days:)
      @db = db
      @retention_days = self.class.retention_days!("retention_days" => retention_days)
      @lock = Monitor.new
      @pruned_at = nil
    end

    # msg: the JSON-RPC request (a Hash with an id); board: the tool is one that takes a card's `id`; known: a callable
    # (kind, value) → whether the server knows that :method, :tool or :project — a client-chosen string that is not
    # known is stored as "(unknown)" (a project as NULL), so a client cannot write its own text into the table.
    # The block runs the call and returns [response, outcome, error]; record returns the response.
    def record(scope:, msg:, board:, errors:, known:)
      params = msg["params"].is_a?(Hash) ? msg["params"] : {}
      args = params["arguments"]
      row = { at: Clock.epoch, scope: scope.to_s, method: name(known, :method, msg["method"]),
              tool: msg["method"] == "tools/call" ? name(known, :tool, params["name"]) : nil,
              outcome: "started", card_id: board ? card_id(args) : nil, project: project(known, args), }
      id = insert(row)
      started = Clock.monotonic
      response, outcome, error = run(id, started, errors) { yield }
      finish(id, outcome, error, started, errors)
      response
    end

    private

    def run(id, started, errors)
      yield
    rescue StandardError => e
      complete(id, "tool_error", e.class.name, started, errors)
      raise
    end

    def insert(row)
      @db[:mcp_calls].insert(row)
    rescue StandardError => e
      raise Failed, "call log write failed: #{e.class}"
    end

    # After the call ran its response is the client's, whatever the log does (a -32603 would make an agent retry a
    # write that happened): a record that cannot be completed or pruned is one line on the Rack error stream — the
    # time, the row id, the exception class, never an argument value — and the row stays `started`.
    def finish(id, outcome, error, started, errors)
      complete(id, outcome, error, started, errors)
      prune(id, errors)
    end

    def complete(id, outcome, error, started, errors)
      @db[:mcp_calls].where(id: id).update(outcome: outcome, error: error,
                                           duration_ms: ((Clock.monotonic - started) * 1000).round)
    rescue StandardError => e
      report(errors, id, "complete", e)
    end

    def prune(id, errors)
      @lock.synchronize do
        now = Clock.monotonic
        return if @pruned_at && now - @pruned_at < PRUNE_EVERY_SECONDS

        cutoff = Clock.epoch - (@retention_days * DAY)
        @db[:mcp_calls].where(Sequel[:at] < cutoff).delete
        @pruned_at = now
      end
    rescue StandardError => e
      report(errors, id, "prune", e)
    end

    def report(errors, id, step, error)
      errors.puts("#{Clock.now.utc.iso8601} mcp call log #{step} failed: row #{id} #{error.class}")
    end

    UNKNOWN = "(unknown)"
    INT4_MAX = (2**31) - 1

    def name(known, kind, value)
      value.is_a?(String) && value.length <= NAME_CHARS && known.call(kind, value) ? value : UNKNOWN
    end

    def card_id(args)
      id = args.is_a?(Hash) ? args["id"] : nil
      id.is_a?(Integer) && id.between?(1, INT4_MAX) ? id : nil
    end

    def project(known, args)
      value = args.is_a?(Hash) ? args["project"] : nil
      value.is_a?(String) && value.length <= NAME_CHARS && known.call(:project, value) ? value : nil
    end
  end
end
