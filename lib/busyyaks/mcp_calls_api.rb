# frozen_string_literal: true

require "sequel"
require_relative "clock"
require_relative "mcp_call_log"

module Busyyaks
  # GET /api/mcp_calls (card 823) as [status, body]: the MCP call log, newest first.
  #   params: scope (operator | board | report), tool, card (int), outcome (McpCallLog::OUTCOMES), before (an id: the
  #           rows below it), limit (1..100; 50 when absent — a page size), hours (1..720: only the last N hours; absent =
  #           no window — the summary's window, so a page's rows and figures agree)
  #   200 {calls: [{id, at, scope, actor, method, tool, card_id, project, outcome, error, duration_ms}],
  #        next_before: id | null (null = no older row)} · 400 {error} a bad value · 503 {error} the database is down
  module McpCallsAPI
    module_function

    SCOPES = %w[operator board report].freeze
    DEFAULT_LIMIT = 50
    MAX_LIMIT = 100
    MAX_HOURS = 720
    COLUMNS = %i[id at scope actor method tool card_id project outcome error duration_ms].freeze

    class Bad < StandardError; end

    def list(params, db:)
      query = parse(params)
      rows = page(db, query)
      more = rows.length > query[:limit]
      rows = rows.first(query[:limit])
      [200, { calls: rows, next_before: more ? rows.last[:id] : nil }]
    rescue Bad => e
      [400, { error: e.message }]
    rescue Sequel::DatabaseError, Sequel::DatabaseConnectionError => e
      [503, { error: "the call log is unreadable: #{e.class}" }]
    end

    def page(db, query)
      ds = db[:mcp_calls].select(*COLUMNS).reverse(:id).limit(query[:limit] + 1)
      ds = ds.where(scope: query[:scope]) if query[:scope]
      ds = ds.where(tool: query[:tool]) if query[:tool]
      ds = ds.where(card_id: query[:card]) if query[:card]
      ds = ds.where(outcome: query[:outcome]) if query[:outcome]
      ds = ds.where(Sequel[:id] < query[:before]) if query[:before]
      ds = ds.where(Sequel[:at] >= Clock.epoch - (query[:hours] * 3600)) if query[:hours]
      ds.all
    end

    def parse(params)
      { scope: choice(params, "scope", SCOPES), tool: text(params, "tool"),
        card: int(params, "card", 1), outcome: choice(params, "outcome", McpCallLog::OUTCOMES),
        before: int(params, "before", 1), hours: int(params, "hours", 1, MAX_HOURS),
        limit: int(params, "limit", 1, MAX_LIMIT) || DEFAULT_LIMIT, }
    end

    def choice(params, key, allowed)
      value = params[key]
      return nil if value.nil?
      raise Bad, "#{key} must be one of #{allowed.join(', ')}" unless allowed.include?(value)

      value
    end

    def text(params, key)
      value = params[key]
      return nil if value.nil?
      ok = value.is_a?(String) && value.length.between?(1, McpCallLog::NAME_CHARS)
      raise Bad, "#{key} must be 1..#{McpCallLog::NAME_CHARS} characters" unless ok

      value
    end

    def int(params, key, min, max = nil)
      value = params[key]
      return nil if value.nil?

      n = value.is_a?(String) && value.match?(/\A\d{1,15}\z/) ? value.to_i : nil
      raise Bad, "#{key} must be an integer #{min}..#{max || 'up'}" unless n && n >= min && (max.nil? || n <= max)

      n
    end
  end
end
