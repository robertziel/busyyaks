# frozen_string_literal: true

require "sequel"
require_relative "agent_usage_query"
require_relative "agent_settings"

module Busyyaks
  # GET /api/usage/summary as [status, body]: what the agents spent in the last `hours`, grouped.
  #   params: hours (1..2160; 24 when absent — a window, not a data fallback), group_by (type · column · project · card ·
  #           model; type when absent), the filters of AgentUsageQuery (type, project, column, card, model)
  #   200 {hours, since, group_by, retention_days,
  #        totals: {input, output, cache_read, cache_write, messages, tool_calls, unread, sessions},
  #        groups: [{key, input, output, cache_read, cache_write, messages, tool_calls, unread, sessions, share}] (the 50
  #          with the most output; `more` = how many groups are not listed; a count = the sum of the rows that had it, null
  #          when none did; `unread` = the rows of the group that lacked a count, so a figure with unread > 0 is "at
  #          least"; share = the group's part of the output that was read in ALL groups, null when there is none),
  #        more,
  #        read: {last_at, ok_at, generated_at, error} | null (the notifier's last pass at reading the collector: when, the
  #          last one that read, the collector's file's time then, why it failed — no path; null = no pass yet),
  #        series: {bucket_seconds (3600 up to 48 h, else 86400), buckets: [epoch s],
  #                 groups: [{key, input: [..], output: [..], cache_read: [..], cache_write: [..], unread: [..]}],
  #                 rest: {input: [..], output: [..], cache_read: [..], cache_write: [..], unread: [..]} | null} (one
  #          value per bucket: 0 = nothing ran, null = rows ran but none had the count; unread = the bucket's rows that
  #          lacked a count; `rest` = the same per bucket summed over the groups NOT listed (the chart's Other), null when every
  #          group is listed — so groups + rest add up to the totals),
  #        filters: {types, projects, columns, models} (the values present in the window, no filter applied),
  #        unmeasured: [{launcher, sessions}] | null}
  #   unmeasured: the sessions of the window whose launcher's CLI writes no token usage (anything but Claude Code), by
  #   launcher — shown, never counted as 0 tokens; null when the filters (column, card, model) cannot be applied to them.
  #   key null = the rows have none (a session without an agent_sessions record, a card not known). 400 · 503 as /api/usage.
  module AgentUsageSummary
    module_function

    DEFAULT_HOURS = 24
    HOURLY_UP_TO = 48
    TOP = 50
    GROUP_BY = { "type" => :kind, "column" => :column_label, "project" => :project_slug, "card" => :card,
                 "model" => :model, }.freeze
    CLAUDE = "claude_code"

    def summary(params, db:, retention_days:)
      f = AgentUsageQuery.filters(params)
      hours = f[:hours] || DEFAULT_HOURS
      f = f.merge(hours: hours)
      by = params["group_by"] || "type"
      raise AgentUsageQuery::Bad, "group_by must be one of #{GROUP_BY.keys.join(', ')}" unless GROUP_BY.key?(by)

      since = AgentUsageQuery.since(hours)
      [200, body(db, f, by, since).merge(hours: hours, since: since, group_by: by, retention_days: retention_days)]
    rescue AgentUsageQuery::Bad => e
      [400, { error: e.message }]
    rescue Sequel::DatabaseError, Sequel::DatabaseConnectionError => e
      [503, { error: "the usage table is unreadable: #{e.class}" }]
    end

    def body(db, filters, by, since)
      ds = AgentUsageQuery.rows(db, filters, since)
      col = GROUP_BY.fetch(by)
      all = groups(ds, col)
      listed = all.first(TOP)
      { totals: totals(ds), groups: listed.map { |g| share(g, all) }, more: all.size - listed.size,
        series: series(ds, col, listed.map { |g| g[:key] }, filters[:hours]),
        filters: present(AgentUsageQuery.rows(db, {}, since)), unmeasured: unmeasured(db, filters, since),
        read: db[:agent_usage_reads].first(id: 1)&.slice(:last_at, :ok_at, :generated_at, :error), }
    end

    def totals(ds)
      row = ds.select(*AgentUsageQuery.sums, Sequel.lit("COUNT(DISTINCT session_id)").as(:sessions)).first
      AgentUsageQuery.counts(row).merge(sessions: row[:sessions].to_i)
    end

    # every group, the one with the most output first (a group whose output is unknown after those that have one)
    def groups(ds, col)
      rows = ds.select(Sequel[col].as(:key), *AgentUsageQuery.sums, Sequel.lit("COUNT(DISTINCT session_id)").as(:sessions))
               .group(col).all
      rows.map { |r| { key: r[:key], **AgentUsageQuery.counts(r), sessions: r[:sessions].to_i } }
          .sort_by { |g| [g[:output].nil? ? 1 : 0, -g[:output].to_i, g[:key].to_s] }
    end

    def share(group, all)
      total = all.sum { |g| g[:output] || 0 }
      group.merge(share: group[:output] && total.positive? ? (group[:output].to_f / total).round(4) : nil)
    end

    def series(ds, col, keys, hours)
      size = hours <= HOURLY_UP_TO ? 3600 : 86_400
      first = AgentUsageQuery.since(hours) / size * size
      buckets = (first..Clock.epoch).step(size).to_a
      bucket = Sequel.lit("(at / #{size}) * #{size}")
      sums = AgentUsageQuery::KINDS.map { |k| AgentUsageQuery.sum(k).as(k.to_sym) }
      rows = ds.select(Sequel[col].as(:key), bucket.as(:bucket), *sums, AgentUsageQuery::UNREAD.as(:unread))
               .group(col, bucket).all
      by_key = rows.group_by { |r| r[:key] }
      { bucket_seconds: size, buckets: buckets,
        groups: keys.map { |k| series_of(k, by_key.fetch(k, []), buckets) },
        rest: rest_of(by_key.reject { |k, _| keys.include?(k) }.values.flatten, buckets), }
    end

    # the groups NOT listed, summed per bucket (the rows are the ones already read): nil when every group is listed
    def rest_of(rows, buckets)
      return nil if rows.empty?

      by_bucket = rows.group_by { |r| r[:bucket].to_i }
      counts = AgentUsageQuery::KINDS.to_h do |kind|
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
      counts = AgentUsageQuery::KINDS.to_h do |kind|
        [kind.to_sym, buckets.map { |b| at[b] ? at[b][kind.to_sym]&.to_i : 0 }]
      end
      { key: key, **counts, unread: buckets.map { |b| at[b] ? at[b][:unread].to_i : 0 } }
    end

    def present(ds)
      { types: ds.exclude(kind: nil).distinct.order(:kind).select_map(:kind),
        projects: ds.exclude(project_slug: nil).distinct.order(:project_slug).select_map(:project_slug),
        columns: ds.exclude(column_label: nil).distinct.order(:column_label).select_map(:column_label),
        models: ds.distinct.order(:model).select_map(:model), }
    end

    # the sessions of the window run by a launcher whose CLI writes no transcript usage, by launcher (the type and project
    # filters apply; the column, card and model ones cannot: null then)
    def unmeasured(db, filters, since)
      return nil if filters.values_at(:column, :card, :model).any?

      keys = launchers(db).reject { |l| l["kind"] == CLAUDE }.map { |l| l["key"] }
      return [] if keys.empty? || filters[:type]&.start_with?("subagent")

      ds = db[:agent_sessions].where(launcher_key: keys).where(Sequel[:launched_at] <= Clock.epoch)
                              .where(Sequel.|({ ended_at: nil }, Sequel[:ended_at] >= since))
      ds = ds.where(project_slug: filters[:project]) if filters[:project]
      ds = ds.where(type_key: filters[:type]) if filters[:type]
      ds.group_and_count(:launcher_key).order(:launcher_key).map { |r| { launcher: r[:launcher_key], sessions: r[:count] } }
    end

    def launchers(db) = Array(AgentSettings.current(db)[:doc]["launchers"]).select { |l| l.is_a?(Hash) }
  end
end
