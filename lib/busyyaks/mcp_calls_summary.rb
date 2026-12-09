# frozen_string_literal: true

require "sequel"
require_relative "clock"
require_relative "mcp_call_log"
require_relative "mcp_calls_api"

module Busyyaks
  # GET /api/mcp_calls/summary (card 823) as [status, body]: what the MCP call log holds for the last `hours`.
  #   params: hours (1..720; 24 when absent — a window, not a data fallback)
  #   200 {hours, since (epoch s), retention_days, total, by_outcome {ok, tool_error, refused, rpc_error, started},
  #        by_scope {operator, board, report}, p50_ms, p95_ms (every call of the window with a duration; null = none),
  #        slowest_ms (null = none), tools: [{tool, calls, errors (tool_error + rpc_error), p50_ms, p95_ms}] (the 20
  #        most called tools/call tools)} · 400 {error} · 503 {error} the database is down
  # Counts are SQL aggregates; the percentiles (nearest rank) are computed here over the window's durations, which is the
  # same on SQLite and PostgreSQL. That loads the window's duration column (one integer per timed call) into Ruby:
  # bounded by hours <= 720 and by the retention, so no row cap.
  module McpCallsSummary
    module_function

    DEFAULT_HOURS = 24
    MAX_HOURS = McpCallsAPI::MAX_HOURS
    TOP_TOOLS = 20
    ERROR_OUTCOMES = %w[tool_error rpc_error].freeze

    def summary(params, db:, retention_days:)
      hours = McpCallsAPI.int(params, "hours", 1, MAX_HOURS) || DEFAULT_HOURS
      since = Clock.epoch - (hours * 3600)
      window = db[:mcp_calls].where(Sequel[:at] >= since)
      body = { hours: hours, since: since, retention_days: retention_days, total: window.count }
      body.merge!(counts(window), durations(window), tools: tools(window))
      [200, body]
    rescue McpCallsAPI::Bad => e
      [400, { error: e.message }]
    rescue Sequel::DatabaseError, Sequel::DatabaseConnectionError => e
      [503, { error: "the call log is unreadable: #{e.class}" }]
    end

    def counts(window)
      { by_outcome: group_counts(window, :outcome, McpCallLog::OUTCOMES),
        by_scope: group_counts(window, :scope, McpCallsAPI::SCOPES), }
    end

    def group_counts(window, column, keys)
      found = window.group_and_count(column).to_h { |r| [r[column], r[:count]] }
      keys.to_h { |k| [k.to_sym, found.fetch(k, 0)] }
    end

    def durations(window)
      all = window.exclude(duration_ms: nil).select_map(:duration_ms).sort
      { p50_ms: percentile(all, 50), p95_ms: percentile(all, 95), slowest_ms: all.last }
    end

    def tools(window)
      calls = window.exclude(tool: nil).group_and_count(:tool).order(Sequel.desc(:count), :tool).limit(TOP_TOOLS).all
      names = calls.map { |r| r[:tool] }
      errors = window.where(tool: names, outcome: ERROR_OUTCOMES).group_and_count(:tool).to_h { |r| [r[:tool], r[:count]] }
      times = window.where(tool: names).exclude(duration_ms: nil).select_hash_groups(:tool, :duration_ms)
      calls.map { |r| tool_row(r, errors, times.fetch(r[:tool], []).sort) }
    end

    def tool_row(row, errors, times)
      { tool: row[:tool], calls: row[:count], errors: errors.fetch(row[:tool], 0),
        p50_ms: percentile(times, 50), p95_ms: percentile(times, 95), }
    end

    # nearest rank over a sorted list; nil when there is nothing to rank
    def percentile(sorted, pct)
      return nil if sorted.empty?

      sorted[[(pct * sorted.length / 100.0).ceil - 1, 0].max]
    end
  end
end
