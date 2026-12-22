# frozen_string_literal: true

require "sequel"
require_relative "agent_usage_query"
require_relative "agent_settings"

module Busyyaks
  # GET /api/usage/summary as [status, body]: what the agents spent in a window, grouped.
  #   params: the window of AgentUsageQuery (hours, 24 when absent — a window, not a data fallback — or from + to), its
  #           filters (type, project, column, card, model, session, none), group_by (type · column · project · card ·
  #           model · session; type when absent), metric (one of the six counts, output when absent: ranks the groups)
  #   200 {hours (null for a range), from, to (null for hours), since, until (epoch s, exclusive), group_by, metric,
  #        retention_days, first_at (the oldest row of the whole table, null when empty),
  #        totals: {input, output, cache_read, cache_write, messages, tool_calls, unread, sessions, active_minutes},
  #        previous: {since, until, totals} | null (the equally long window right before, same filters; null when the
  #          history does not reach back to its start, or when the range has not ended: its `until` is after now),
  #        groups: [{key, ...the counts of totals, share}] (the 50 with the most of `metric`, unknown last; `more` = how many
  #          groups are not listed; a count = the sum of the rows that had it, null when none did; `unread` = the rows of the
  #          group that lacked a count, so a figure with unread > 0 is "at least"; share = the group's part of the `metric`
  #          that was read in ALL groups, null when there is none). By card a group also has `label` (the card's title) and
  #          `project` (the card's project); by session (key = the session id) `label` = the tmux session name. Both null
  #          when not known; a card on hold is never named.
  #        more,
  #        read: {last_at, ok_at, generated_at, error} | null (the notifier's last pass at reading the collector: when, the
  #          last one that read, the collector's file's time then, why it failed — no path; null = no pass yet),
  #        series: {bucket_seconds (3600 up to a 48 h window, else 86400), buckets: [epoch s] (none after now),
  #                 groups: [{key, input: [..], output: [..], cache_read: [..], cache_write: [..], messages: [..],
  #                           tool_calls: [..], unread: [..]}],
  #                 rest: {the same without key} | null} (one value per bucket: 0 = nothing ran, null = rows ran but none
  #          had the count; unread = the bucket's rows that lacked a count; `rest` = the same per bucket summed over the
  #          groups NOT listed (the chart's Other), null when every group is listed — so groups + rest add up to the totals),
  #        filters: {types, projects, columns, models, cards: [{id, title}] (the 100 with the newest activity), none: [..]}
  #          (the values present in the window, each list with every filter but its own applied; `none` = the dimensions
  #          that have rows without a value),
  #        unmeasured: [{launcher, sessions}] | null}
  #   active_minutes: distinct (session, subagent, minute) — the agent-minutes in which a message was written.
  #   unmeasured: the sessions of the window whose launcher's CLI writes no token usage (anything but Claude Code), by
  #   launcher — shown, never counted as 0 tokens; null when the filters (column, card, model, session, none) cannot be
  #   applied to them.
  #   key null = the rows have none (a session without an agent_sessions record, a card not known). 400 · 503 as /api/usage.
  module AgentUsageSummary
    module_function

    DEFAULT_HOURS = 24
    HOURLY_UP_TO = 48 * 3600
    TOP = 50
    CARD_CHOICES = 100
    GROUP_BY = { "type" => :kind, "column" => :column_label, "project" => :project_slug, "card" => :card,
                 "model" => :model, "session" => :session_id, }.freeze
    # what else a group row names, by group_by: the row's key → the dataset column it is read off
    NAMED = { "card" => { label: :card_title, project: :card_project }, "session" => { label: :session } }.freeze
    CLAUDE = "claude_code"

    def summary(params, db:, retention_days:)
      query = parse(params)
      [200, body(db, query).merge(head(query, retention_days))]
    rescue AgentUsageQuery::Bad => e
      [400, { error: e.message }]
    rescue Sequel::DatabaseError, Sequel::DatabaseConnectionError => e
      [503, { error: "the usage table is unreadable: #{e.class}" }]
    end

    # → {filters:, window:, by:, metric:}
    def parse(params)
      { filters: AgentUsageQuery.filters(params), window: AgentUsageQuery.window(params, DEFAULT_HOURS),
        by: AgentUsageQuery.choice(params, "group_by", GROUP_BY.keys) || "type",
        metric: AgentUsageQuery.metric(params), }
    end

    def head(query, retention_days)
      window = query[:window]
      { hours: window.hours, from: window.from, to: window.to, since: window.since, until: window.ends,
        group_by: query[:by], metric: query[:metric], retention_days: retention_days, }
    end

    def body(db, query)
      filters, window, by, metric = query.values_at(:filters, :window, :by, :metric)
      ds = AgentUsageQuery.rows(db, filters, window)
      all = groups(ds, by, metric)
      listed = all.first(TOP)
      first_at = db[:agent_usage].min(:at)
      { first_at: first_at, totals: totals(ds), previous: previous(db, filters, window, first_at),
        groups: with_share(listed, all, metric), more: all.size - listed.size,
        series: series(ds, by, listed.map { |g| g[:key] }, window),
        filters: facets(db, filters, window), unmeasured: unmeasured(db, filters, window),
        read: db[:agent_usage_reads].first(id: 1)&.slice(:last_at, :ok_at, :generated_at, :error), }
    end

    def totals(ds)
      row = ds.select(*AgentUsageQuery.sums, Sequel.lit("COUNT(DISTINCT session_id)").as(:sessions)).first
      AgentUsageQuery.counts(row).merge(sessions: row[:sessions].to_i,
                                        active_minutes: ds.select(:session_id, :agent_id, :at).distinct.from_self.count)
    end

    def previous(db, filters, window, first_at)
      before = window.previous
      # a range that has not ended is not comparable with a whole period before it
      return nil if window.ends > Clock.epoch || first_at.nil? || first_at > before.since

      { since: before.since, until: before.ends, totals: totals(AgentUsageQuery.rows(db, filters, before)) }
    end

    # every group, the one with the most of the metric first (a group whose figure is unknown after those that have one)
    def groups(ds, by, metric)
      col = GROUP_BY.fetch(by)
      minutes = active_minutes(ds, col)
      named = NAMED.fetch(by, {})
      names = named.map { |key, from| Sequel.function(:max, from).as(key) }
      rows = ds.select(Sequel[col].as(:key), *names, *AgentUsageQuery.sums,
                       Sequel.lit("COUNT(DISTINCT session_id)").as(:sessions)).group(col).all
      metric = metric.to_sym
      rows.map { |r| group(r, named.keys, minutes) }
          .sort_by { |g| [g[metric].nil? ? 1 : 0, -g[metric].to_i, g[:key].to_s] }
    end

    def group(row, named, minutes)
      { key: row[:key], **named.to_h { |k| [k, row[k]] }, **AgentUsageQuery.counts(row), sessions: row[:sessions].to_i,
        active_minutes: minutes.fetch(row[:key]), }
    end

    def active_minutes(ds, col)
      ds.select(Sequel[col].as(:key), :session_id, :agent_id, :at).distinct.from_self(alias: :m)
        .group_and_count(:key).to_h { |r| [r[:key], r[:count].to_i] }
    end

    def with_share(listed, all, metric)
      metric = metric.to_sym
      total = all.sum { |g| g[metric] || 0 }
      listed.map { |g| g.merge(share: g[metric] && total.positive? ? (g[metric].to_f / total).round(4) : nil) }
    end

    def bucket_seconds(window) = window.seconds <= HOURLY_UP_TO ? 3600 : 86_400

    # the start of every bucket of the window, none after now
    def buckets(window)
      size = bucket_seconds(window)
      first = window.since / size * size
      last = [window.ends - (window.upto ? 1 : 0), Clock.epoch].min
      (first..last).step(size).to_a
    end

    # one row per (group key, bucket that has rows), with the counts
    def bucket_rows(ds, by, window)
      size = bucket_seconds(window)
      col = GROUP_BY.fetch(by)
      bucket = Sequel.lit("(at / #{size}) * #{size}")
      ds.select(Sequel[col].as(:key), bucket.as(:bucket), *AgentUsageQuery.sums).group(col, bucket).all
    end

    def series(ds, by, keys, window)
      starts = buckets(window)
      by_key = bucket_rows(ds, by, window).group_by { |r| r[:key] }
      { bucket_seconds: bucket_seconds(window), buckets: starts,
        groups: keys.map { |k| series_of(k, by_key.fetch(k, []), starts) },
        rest: rest_of(by_key.reject { |k, _| keys.include?(k) }.values.flatten, starts), }
    end

    # the groups NOT listed, summed per bucket (the rows are the ones already read): nil when every group is listed
    def rest_of(rows, buckets)
      return nil if rows.empty?

      by_bucket = rows.group_by { |r| r[:bucket].to_i }
      counts = AgentUsageQuery::COUNTS.to_h do |kind|
        [kind.to_sym, buckets.map { |b| rest_sum(by_bucket[b], kind.to_sym) }]
      end
      { **counts, unread: buckets.map { |b| (by_bucket[b] || []).sum { |r| r[:unread].to_i } } }
    end

    # 0 = nothing ran; nil = rows ran but none had the count
    def rest_sum(rows, kind)
      return 0 if rows.nil?

      vals = rows.filter_map { |r| r[kind]&.to_i }
      vals.empty? ? nil : vals.sum
    end

    def series_of(key, rows, buckets)
      at = rows.to_h { |r| [r[:bucket].to_i, r] }
      counts = AgentUsageQuery::COUNTS.to_h do |kind|
        [kind.to_sym, buckets.map { |b| at[b] ? at[b][kind.to_sym]&.to_i : 0 }]
      end
      { key: key, **counts, unread: buckets.map { |b| at[b] ? at[b][:unread].to_i : 0 } }
    end

    # each list: the window under every filter but the list's own
    def facets(db, filters, window)
      of = ->(dim) { AgentUsageQuery.rows(db, without(filters, dim), window) }
      { types: values(of.call(:type), :kind), projects: values(of.call(:project), :project_slug),
        columns: values(of.call(:column), :column_label), models: values(of.call(:model), :model),
        cards: card_choices(of.call(:card)),
        none: AgentUsageQuery::NONE_OF.reject { |dim, col| of.call(dim).where(col => nil).empty? }.keys, }
    end

    def without(filters, dim) = filters.merge(dim => nil, none: filters[:none] - [dim])

    def values(ds, col) = ds.exclude(col => nil).distinct.order(col).select_map(col)

    def card_choices(ds)
      ds.exclude(card: nil).group(:card, :card_title)
        .select(:card, :card_title, Sequel.function(:max, :last_at).as(:newest))
        .order(Sequel.desc(:newest), :card).limit(CARD_CHOICES).map { |r| { id: r[:card], title: r[:card_title] } }
    end

    # the sessions of the window run by a launcher whose CLI writes no transcript usage, by launcher (the type and project
    # filters apply; the column, card, model, session and `none` ones cannot: null then)
    def unmeasured(db, filters, window)
      return nil if filters.values_at(:column, :card, :model, :session).any? || filters[:none].any?

      keys = launchers(db).reject { |l| l["kind"] == CLAUDE }.map { |l| l["key"] }
      return [] if keys.empty? || filters[:type]&.start_with?("subagent")

      ds = db[:agent_sessions].where(launcher_key: keys).where(Sequel[:launched_at] <= [window.ends, Clock.epoch].min)
                              .where(Sequel.|({ ended_at: nil }, Sequel[:ended_at] >= window.since))
      ds = ds.where(project_slug: filters[:project]) if filters[:project]
      ds = ds.where(type_key: filters[:type]) if filters[:type]
      ds.group_and_count(:launcher_key).order(:launcher_key).map { |r| { launcher: r[:launcher_key], sessions: r[:count] } }
    end

    def launchers(db) = Array(AgentSettings.current(db)[:doc]["launchers"]).select { |l| l.is_a?(Hash) }
  end
end
