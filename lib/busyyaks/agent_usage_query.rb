# frozen_string_literal: true

require "date"
require "sequel"
require_relative "clock"
require_relative "mcp_calls_api"

module Busyyaks
  # The window, the filters and the one dataset behind GET /api/usage, /api/usage/summary and /api/usage/export: the
  # `agent_usage` rows as the API names them —
  #   kind     what the row ran as: the agent type's key for a session, `subagent:<role>` for a subagent that loaded a
  #            busyyaks brief, `subagent` for one that loaded none (role unknown)
  #   card     the card the row was attributed to, NULL when that card is on hold (a card on hold is not named anywhere in
  #            the API) or no longer exists; `card_title` and `card_project` are NULL with it
  # Window (all three endpoints): `hours` (1..2160), or `from` + `to` (YYYY-MM-DD, UTC days, both inclusive, at most 90
  # days) — both of the pair or neither, never beside `hours`.
  # Filters (all optional, a bad value is a 400): type (a kind), project, column (a column NAME), card, model, session (a
  # session id: the session and its subagents), none (a comma list of type, project, column, card: the rows where that
  # dimension is not known; not beside the filter of the same dimension).
  # A count is the sum of the rows that HAD it (NULL only when no row of the group has it) and every sum comes with
  # `unread`: how many of its rows lacked a count (nobody could read it) — a figure with unread > 0 is "at least" and is
  # never shown without that mark.
  module AgentUsageQuery
    module_function

    Bad = McpCallsAPI::Bad
    MAX_HOURS = 2160
    MAX_DAYS = 90
    DAY = 86_400
    DATE = /\A\d{4}-\d{2}-\d{2}\z/
    TYPE = /\A(subagent(:[a-z0-9][a-z0-9_-]{0,39})?|[A-Za-z0-9][\w-]{0,59})\z/
    TEXT_CHARS = 200
    COUNTS = %w[input output cache_read cache_write messages tool_calls].freeze
    ORDERS = %w[recent top].freeze
    # the dimensions a row can lack (`none`), as filter → column of the dataset
    NONE_OF = { type: :kind, project: :project_slug, column: :column_label, card: :card }.freeze
    FILTERED = { **NONE_OF, model: :model, session: :session_id }.freeze
    COLUMN_OF = { "input" => :input_tokens, "output" => :output_tokens, "cache_read" => :cache_read_tokens,
                  "cache_write" => :cache_write_tokens, "messages" => :messages, "tool_calls" => :tool_calls, }.freeze
    VISIBLE_CARD = "cards.id IS NOT NULL AND cards.on_hold_at IS NULL"
    CARD_SQL = "CASE WHEN #{VISIBLE_CARD} THEN agent_usage.card_id END".freeze
    CARD_TITLE_SQL = "CASE WHEN #{VISIBLE_CARD} THEN cards.title END".freeze
    CARD_PROJECT_SQL = "CASE WHEN #{VISIBLE_CARD} THEN cards.project_slug END".freeze
    KIND_SQL = "CASE WHEN agent_usage.agent_id = '' THEN agent_usage.type_key WHEN agent_usage.role IS NULL THEN 'subagent' " \
               "ELSE 'subagent:' || agent_usage.role END"
    PASS = %i[id session_id agent_id model at last_at role session project_slug column_label input_tokens output_tokens
              cache_read_tokens cache_write_tokens messages tool_calls].freeze

    # since = the first second of the window (nil = no window), upto = the first second after a from/to range (nil for an
    # `hours` window, which has no upper bound); ends = the window's end as answered (upto, else now)
    Window = Data.define(:hours, :from, :to, :since, :upto, :ends) do
      def seconds = ends - since
      # the equally long window right before this one
      def previous = with(hours: nil, from: nil, to: nil, since: since - seconds, upto: since, ends: since)
    end

    # → the Window; default_hours = the window of a request that names none (nil = the whole retention)
    def window(params, default_hours)
      return range(params) if params.key?("from") || params.key?("to")

      hours = McpCallsAPI.int(params, "hours", 1, MAX_HOURS) || default_hours
      now = Clock.epoch
      Window.new(hours: hours, from: nil, to: nil, since: hours && (now - (hours * 3600)), upto: nil, ends: now)
    end

    def range(params)
      raise Bad, "hours cannot be given together with from and to" if params.key?("hours")

      from = date(params, "from")
      to = date(params, "to")
      raise Bad, "from must not be after to" if from > to
      raise Bad, "from..to must be at most #{MAX_DAYS} days" if (to - from).to_i >= MAX_DAYS

      since = epoch_of(from)
      upto = epoch_of(to) + DAY
      Window.new(hours: nil, from: from.iso8601, to: to.iso8601, since: since, upto: upto, ends: upto)
    end

    def date(params, key)
      value = params[key]
      raise Bad, "#{key} is required beside #{key == 'from' ? 'to' : 'from'}" if value.nil?

      ok = value.is_a?(String) && value.match?(DATE) && Date.valid_date?(*value.split("-").map(&:to_i))
      raise Bad, "#{key} must be a date YYYY-MM-DD" unless ok

      Date.iso8601(value)
    end

    def epoch_of(date) = Time.utc(date.year, date.month, date.day).to_i

    # → {type:, project:, column:, card:, model:, session:, none: [dimension, …]}
    def filters(params)
      type = params["type"]
      raise Bad,
"type must be an agent type key, subagent:<role> or subagent" unless type.nil? || (type.is_a?(String) && type.match?(TYPE))

      found = { type: type, project: text(params, "project"), column: text(params, "column"),
                card: McpCallsAPI.int(params, "card", 1), model: text(params, "model"),
                session: text(params, "session"), }
      found.merge(none: none(params, found))
    end

    def none(params, filters)
      value = params["none"]
      return [] if value.nil?

      names = value.is_a?(String) ? value.split(",", -1) : []
      allowed = NONE_OF.keys.map(&:to_s)
      bad = names.empty? || !names.all? { |n| allowed.include?(n) }
      raise Bad, "none must be a comma list of #{allowed.join(', ')}" if bad

      dims = names.uniq.map(&:to_sym)
      both = dims.find { |d| !filters[d].nil? }
      raise Bad, "none=#{both} cannot be given together with #{both}" if both

      dims
    end

    def text(params, key)
      value = params[key]
      return nil if value.nil?
      raise Bad, "#{key} must be 1..#{TEXT_CHARS} characters" unless value.is_a?(String) && value.length.between?(1, TEXT_CHARS)

      value
    end

    def metric(params) = choice(params, "metric", COUNTS) || "output"
    def order(params) = choice(params, "order", ORDERS) || "recent"
    def choice(params, key, allowed) = McpCallsAPI.choice(params, key, allowed)

    # the rows of the window that match the filters
    def rows(db, filters, window)
      inner = db[:agent_usage].left_join(:cards, id: Sequel[:agent_usage][:card_id])
                              .select(*PASS.map { |c| Sequel[:agent_usage][c] }, Sequel.lit(CARD_SQL).as(:card),
                                      Sequel.lit(CARD_TITLE_SQL).as(:card_title),
                                      Sequel.lit(CARD_PROJECT_SQL).as(:card_project), Sequel.lit(KIND_SQL).as(:kind))
      narrow(within(db.from(inner.as(:u)), window), filters)
    end

    def within(dataset, window)
      dataset = dataset.where(Sequel[:at] >= window.since) if window.since
      window.upto ? dataset.where(Sequel[:at] < window.upto) : dataset
    end

    def narrow(dataset, filters)
      FILTERED.each { |key, col| dataset = dataset.where(col => filters[key]) unless filters[key].nil? }
      Array(filters[:none]).reduce(dataset) { |ds, dim| ds.where(NONE_OF.fetch(dim) => nil) }
    end

    # SUM(col) of the rows that have it: NULL when none does
    def sum(kind) = Sequel.function(:sum, COLUMN_OF.fetch(kind))

    # how many rows of the group lack any count
    UNREAD = Sequel.lit("SUM(CASE WHEN #{COLUMN_OF.values.join(' IS NULL OR ')} IS NULL THEN 1 ELSE 0 END)")

    def sums = COUNTS.map { |k| sum(k).as(k.to_sym) } + [UNREAD.as(:unread)]

    # the counts of a result row as Integers (a PostgreSQL sum is a bigint, or a numeric): nil stays nil
    def counts(row) = COUNTS.to_h { |k| [k.to_sym, row[k.to_sym]&.to_i] }.merge(unread: row[:unread].to_i)
  end
end
