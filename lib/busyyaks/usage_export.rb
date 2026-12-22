# frozen_string_literal: true

require "time"
require_relative "agent_usage_api"
require_relative "agent_usage_summary"
require_relative "usage_export/csv_writer"
require_relative "usage_export/xlsx_writer"
require_relative "usage_export/json_writer"

module Busyyaks
  # GET /api/usage/export as [status, body]: the usage figures as a file. The figures are the ones of
  # /api/usage and /api/usage/summary (AgentUsageQuery, AgentUsageSummary, AgentUsageAPI): no second sum.
  #   params: what (groups · activity · series) and format (csv · xlsx · json), both required, plus the window (hours, 24
  #           when absent, or from + to), the filters, group_by, metric and order of those two endpoints
  #   200 → {filename:, type:, data:}: every row, never cut (no TOP 50, no limit, no Other)
  #     groups   one row per group: the group's columns (type · project · column · model · card, card_title, project ·
  #              session_id, session), the six counts, unread, sessions, active_minutes, share
  #     activity one row per entry, in `order`: first_at, last_at, session, session_id, agent_id, type, project, card,
  #              card_title, column, model, the six counts, unread
  #     series   one row per bucket and group: bucket, bucket_seconds, the group's columns, the six counts, unread (0 =
  #              nothing ran)
  #   Times are ISO 8601 UTC; an unknown value is an empty cell (csv, xlsx) or null (json).
  #   400 {error} a bad value · 422 {error} more than EXPORT_MAX rows · 503 {error} the database is down
  module UsageExport
    module_function

    EXPORT_MAX = 50_000
    WHAT = %w[groups activity series].freeze
    FORMATS = { "csv" => CsvWriter, "xlsx" => XlsxWriter, "json" => JsonWriter }.freeze
    GROUP_HEADS = { "type" => %i[type], "project" => %i[project], "column" => %i[column], "model" => %i[model],
                      "card" => %i[card card_title project], "session" => %i[session_id session], }.freeze
    COUNTS = [*AgentUsageQuery::COUNTS.map(&:to_sym), :unread].freeze
    ENTRY = [:first_at, :last_at, :session, :session_id, :agent_id, :type, :project, :card, :card_title, :column, :model,
             *COUNTS,].freeze

    class TooMany < StandardError; end

    def max_rows = EXPORT_MAX

    def export(params, db:)
      what = required(params, "what", WHAT)
      format = required(params, "format", FORMATS.keys)
      query = AgentUsageSummary.parse(params).merge(order: AgentUsageQuery.order(params))
      [200, file(what, format, query, send(what, db, query))]
    rescue AgentUsageQuery::Bad => e
      [400, { error: e.message }]
    rescue TooMany => e
      [422, { error: e.message }]
    rescue Sequel::DatabaseError, Sequel::DatabaseConnectionError => e
      [503, { error: "the usage table is unreadable: #{e.class}" }]
    end

    def required(params, key, allowed)
      AgentUsageQuery.choice(params, key, allowed) ||
        raise(AgentUsageQuery::Bad, "#{key} must be one of #{allowed.join(', ')}")
    end

    def file(what, format, query, table)
      writer = FORMATS.fetch(format)
      { filename: "agent-usage-#{what}-#{dates(query[:window]).join('_')}.#{format}", type: writer::TYPE,
        data: writer.write(table, meta(what, query)), }
    end

    # the window's first and last UTC day
    def dates(window)
      return [window.from, window.to] if window.from

      [window.since, window.ends].map { |t| iso(t)[0, 10] }
    end

    def meta(what, query)
      window = query[:window]
      { exported_at: iso(Clock.epoch), what: what,
        window: { since: iso(window.since), until: iso(window.ends), hours: window.hours, from: window.from,
                  to: window.to, },
        filters: query[:filters].reject { |_, v| v.nil? || v == [] }, group_by: query[:by], metric: query[:metric], }
    end

    def iso(epoch) = epoch && Time.at(epoch.to_i).utc.iso8601

    def check!(count)
      return if count <= max_rows

      raise TooMany, "the export has #{count} rows, the limit is #{max_rows}: narrow the window or the filters"
    end

    def dataset(db, query) = AgentUsageQuery.rows(db, query[:filters], query[:window])

    def groups(db, query)
      all = AgentUsageSummary.groups(dataset(db, query), query[:by], query[:metric])
      check!(all.size)
      columns = GROUP_HEADS.fetch(query[:by])
      rows = AgentUsageSummary.with_share(all, all, query[:metric]).map do |g|
        [*group_cells(query[:by], g), *g.values_at(*COUNTS, :sessions, :active_minutes, :share)]
      end
      { columns: [*columns, *COUNTS, :sessions, :active_minutes, :share], rows: rows }
    end

    # the cells of GROUP_HEADS for a group row of AgentUsageSummary.groups
    def group_cells(by, group)
      case by
      when "card" then [group[:key], group[:label], group[:project]]
      when "session" then [group[:key], group[:label]]
      else [group[:key]]
      end
    end

    def activity(db, query)
      ds = dataset(db, query)
      check!(AgentUsageAPI.total(ds))
      entries = AgentUsageAPI.page(ds, order: query[:order], metric: query[:metric], limit: nil)
      rows = entries.map do |row|
        entry = AgentUsageAPI.entry(row)
        entry.merge(first_at: iso(entry[:first_at]), last_at: iso(entry[:last_at])).values_at(*ENTRY)
      end
      { columns: ENTRY, rows: rows }
    end

    def series(db, query)
      ds = dataset(db, query)
      by = query[:by]
      groups = AgentUsageSummary.groups(ds, by, query[:metric])
      buckets = AgentUsageSummary.buckets(query[:window])
      check!(groups.size * buckets.size)
      columns = [:bucket, :bucket_seconds, *GROUP_HEADS.fetch(by), *COUNTS]
      { columns: columns, rows: series_table(ds, query, groups, buckets) }
    end

    def series_table(dataset, query, groups, buckets)
      by = query[:by]
      seconds = AgentUsageSummary.bucket_seconds(query[:window])
      found = AgentUsageSummary.bucket_rows(dataset, by, query[:window]).group_by { |r| r[:key] }
      series = groups.map { |g| [group_cells(by, g), AgentUsageSummary.series_of(g[:key], found.fetch(g[:key], []), buckets)] }
      buckets.each_with_index.flat_map do |bucket, i|
        series.map { |cells, s| [iso(bucket), seconds, *cells, *COUNTS.map { |c| s[c][i] }] }
      end
    end
  end
end
