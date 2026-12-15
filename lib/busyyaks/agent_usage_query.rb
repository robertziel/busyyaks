# frozen_string_literal: true

require "sequel"
require_relative "clock"
require_relative "mcp_calls_api"

module Busyyaks
  # The filters and the one dataset behind GET /api/usage and GET /api/usage/summary: the `agent_usage` rows
  # as the API names them —
  #   kind     what the row ran as: the agent type's key for a session, `subagent:<role>` for a subagent that loaded a
  #            busyyaks brief, `subagent` for one that loaded none (role unknown)
  #   card     the card the row was attributed to, NULL when that card is on hold (a card on hold is not named anywhere in
  #            the API) or no longer exists
  # Filters (all optional, a bad value is a 400): hours (1..2160), type (a kind), project, column (a column NAME), card,
  # model. A count is the sum of the rows that HAD it (NULL only when no row of the group has it) and every sum comes
  # with `unread`: how many of its rows lacked a count (nobody could read it) — a figure with unread > 0 is "at least"
  # and is never shown without that mark.
  module AgentUsageQuery
    module_function

    Bad = McpCallsAPI::Bad
    MAX_HOURS = 2160
    TYPE = /\A(subagent(:[a-z0-9][a-z0-9_-]{0,39})?|[A-Za-z0-9][\w-]{0,59})\z/
    TEXT_CHARS = 200
    KINDS = %w[input output cache_read cache_write].freeze
    COUNTS = %w[input output cache_read cache_write messages tool_calls].freeze
    COLUMN_OF = { "input" => :input_tokens, "output" => :output_tokens, "cache_read" => :cache_read_tokens,
                  "cache_write" => :cache_write_tokens, "messages" => :messages, "tool_calls" => :tool_calls, }.freeze
    CARD_SQL = "CASE WHEN cards.id IS NOT NULL AND cards.on_hold_at IS NULL THEN agent_usage.card_id END"
    KIND_SQL = "CASE WHEN agent_usage.agent_id = '' THEN agent_usage.type_key WHEN agent_usage.role IS NULL THEN 'subagent' " \
               "ELSE 'subagent:' || agent_usage.role END"
    PASS = %i[id session_id agent_id model at last_at role session project_slug column_label input_tokens output_tokens
              cache_read_tokens cache_write_tokens messages tool_calls].freeze

    # → {hours:, type:, project:, column:, card:, model:}; hours is nil when absent
    def filters(params)
      type = params["type"]
      raise Bad,
"type must be an agent type key, subagent:<role> or subagent" unless type.nil? || (type.is_a?(String) && type.match?(TYPE))

      { hours: McpCallsAPI.int(params, "hours", 1, MAX_HOURS), type: type, project: text(params, "project"),
        column: text(params, "column"), card: McpCallsAPI.int(params, "card", 1), model: text(params, "model"), }
    end

    def text(params, key)
      value = params[key]
      return nil if value.nil?
      raise Bad, "#{key} must be 1..#{TEXT_CHARS} characters" unless value.is_a?(String) && value.length.between?(1, TEXT_CHARS)

      value
    end

    # the rows of the window (since: epoch s, nil = no window) that match the filters
    def rows(db, filters, since)
      inner = db[:agent_usage].left_join(:cards, id: Sequel[:agent_usage][:card_id])
                              .select(*PASS.map { |c| Sequel[:agent_usage][c] }, Sequel.lit(CARD_SQL).as(:card),
                                      Sequel.lit(KIND_SQL).as(:kind))
      ds = db.from(inner.as(:u))
      ds = ds.where(Sequel[:at] >= since) if since
      { type: :kind, project: :project_slug, column: :column_label, card: :card, model: :model }.each do |key, col|
        ds = ds.where(col => filters[key]) unless filters[key].nil?
      end
      ds
    end

    # SUM(col) of the rows that have it: NULL when none does
    def sum(kind) = Sequel.function(:sum, COLUMN_OF.fetch(kind))

    # how many rows of the group lack any count
    UNREAD = Sequel.lit("SUM(CASE WHEN #{COLUMN_OF.values.join(' IS NULL OR ')} IS NULL THEN 1 ELSE 0 END)")

    def sums = COUNTS.map { |k| sum(k).as(k.to_sym) } + [UNREAD.as(:unread)]

    # the counts of a result row as Integers (a PostgreSQL sum is a bigint, or a numeric): nil stays nil
    def counts(row) = COUNTS.to_h { |k| [k.to_sym, row[k.to_sym]&.to_i] }.merge(unread: row[:unread].to_i)

    def since(hours) = hours && Clock.epoch - (hours * 3600)
  end
end
