# frozen_string_literal: true

require "sequel"
require_relative "agent_usage_query"

module Busyyaks
  # GET /api/usage as [status, body]: the agents' activity, newest first. One entry = one session (or one
  # subagent of it) on one card and column, on one model: its first and last minute, tokens by kind, messages and tool calls.
  #   params: hours (1..2160; absent = the whole retention), type, project, column, card, model (AgentUsageQuery),
  #           limit (1..500; 50 when absent) — the newest `limit` entries in ONE answer: a longer list is the same query with a
  #           bigger limit, so an entry that ran in between is listed once and none is skipped (no offset, no cursor)
  #   200 {entries: [{first_at, last_at, session, session_id, agent_id, type, project, card, column, model, input, output,
  #        cache_read, cache_write, messages, tool_calls, unread}], total: Integer (the entries matching the filters)}
  #   The order is last_at (newest first), then every grouping column: equal times keep one order.
  #   400 {error} a bad value · 503 {error} the database is down
  # A count is the sum of the minutes that had it (null when none did); `unread` = the minutes of the entry that lacked
  # a count, so a figure with unread > 0 is "at least". Cache read is kept apart from input: never one blended figure.
  module AgentUsageAPI
    module_function

    DEFAULT_LIMIT = 50
    MAX_LIMIT = 500
    GROUP = %i[session_id agent_id session kind project_slug card column_label model].freeze

    def list(params, db:)
      f = AgentUsageQuery.filters(params)
      limit = McpCallsAPI.int(params, "limit", 1, MAX_LIMIT) || DEFAULT_LIMIT
      ds = AgentUsageQuery.rows(db, f, AgentUsageQuery.since(f[:hours]))
      [200, { entries: page(ds, limit).map { |r| entry(r) }, total: ds.select(*GROUP).group(*GROUP).from_self.count }]
    rescue AgentUsageQuery::Bad => e
      [400, { error: e.message }]
    rescue Sequel::DatabaseError, Sequel::DatabaseConnectionError => e
      [503, { error: "the usage table is unreadable: #{e.class}" }]
    end

    def page(ds, limit)
      ds.select(*GROUP, Sequel.function(:min, :at).as(:first_at), Sequel.function(:max, :last_at).as(:last_at),
                *AgentUsageQuery.sums)
        .group(*GROUP).order(Sequel.desc(:last_at), *GROUP).limit(limit).all
    end

    def entry(row)
      { first_at: row[:first_at].to_i, last_at: row[:last_at].to_i, session: row[:session], session_id: row[:session_id],
        agent_id: row[:agent_id], type: row[:kind], project: row[:project_slug], card: row[:card],
        column: row[:column_label], model: row[:model], **AgentUsageQuery.counts(row), }
    end
  end
end
