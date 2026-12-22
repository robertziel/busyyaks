# frozen_string_literal: true

require "test_helper"

# The from/to window, the metric that ranks, the session group and filter, the rows with no value, card titles,
# faceted filter lists, agent-minutes and the window before. On both databases.
class AgentUsageWindowTest < Minitest::Test
  include DBReset
  include AgentUsageCase

  DAY = 86_400

  def day(offset) = Time.at(NOW + (offset * DAY)).utc.strftime("%F")
  def midnight(offset) = ((NOW / DAY) + offset) * DAY
  def total(query) = summary(query)[1].dig("totals", "output")

  def test_from_and_to_are_utc_days_both_inclusive
    usage(0, at: midnight(-3) - 60, output: 1)
    usage(0, session: "a", at: midnight(-3), output: 10)
    usage(0, session: "b", at: midnight(-1) - 60, output: 100)
    usage(0, session: "c", at: midnight(-1), output: 1000)
    query = "?from=#{day(-3)}&to=#{day(-2)}"
    _, body = summary(query)
    assert_equal [110, nil, day(-3), day(-2), midnight(-3), midnight(-1)],
                 [body["totals"]["output"], *body.values_at("hours", "from", "to", "since", "until")]
    assert_equal 2, list(query)[1]["total"]
    assert_equal [3600, 48], [body["series"]["bucket_seconds"], body["series"]["buckets"].size]
    assert_equal 110, body["series"]["groups"].first["output"].sum
    _, three = summary("?from=#{day(-3)}&to=#{day(-1)}")
    assert_equal [DAY, [midnight(-3), midnight(-2), midnight(-1)]],
                 three["series"].values_at("bucket_seconds", "buckets")
  end

  def test_no_bucket_is_after_now
    _, body = summary("?from=#{day(-1)}&to=#{day(5)}")
    assert_equal midnight(0), body["series"]["buckets"].last
    assert_equal [], summary("?from=#{day(3)}&to=#{day(4)}")[1]["series"]["buckets"]
  end

  def test_a_bad_window_is_400_naming_the_parameter
    { "from=#{day(-1)}" => "to", "to=#{day(-1)}" => "from", "from=#{day(-1)}&to=#{day(0)}&hours=24" => "hours",
      "from=#{day(0)}&to=#{day(-1)}" => "from", "from=2026-02-30&to=2026-03-01" => "from",
      "from=2026-01-01&to=x" => "to", "from=&to=#{day(0)}" => "from",
      "from=#{day(-90)}&to=#{day(0)}" => "from..to", }.each do |query, named|
      %w[/api/usage /api/usage/summary].each do |path|
        status, body = get_json("#{path}?#{query}")
        assert_equal 400, status, query
        assert_includes body["error"], named, query
      end
    end
    assert_equal 200, summary("?from=#{day(-89)}&to=#{day(0)}")[0]
  end

  def seed_ranking
    55.times { |i| usage(1, session: "s#{i}", project: "p#{i}", output: 1000 - i, messages: i + 1) }
    usage(1, session: "nil", project: "none-read", output: 5000, messages: nil)
  end

  def test_the_metric_ranks_the_fifty_groups_and_is_what_share_is_of
    seed_ranking
    _, output = summary("?group_by=project")
    _, messages = summary("?group_by=project&metric=messages")
    assert_equal %w[none-read p0], output["groups"].first(2).map { |g| g["key"] }
    assert_equal %w[p54 p53], messages["groups"].first(2).map { |g| g["key"] }
    refute_includes messages["groups"].map { |g| g["key"] }, "none-read", "an unknown figure ranks last"
    assert_equal %w[output messages], [output["metric"], messages["metric"]]
    assert_in_delta 55.0 / 1540, messages["groups"].first["share"], 0.0001
    assert_equal 400, summary("?metric=cost")[0]
  end

  def test_groups_plus_rest_add_up_to_the_totals_for_all_six
    seed_ranking
    _, body = summary("?group_by=project&metric=messages")
    series = body["series"]
    Busyyaks::AgentUsageQuery::COUNTS.each do |kind|
      listed = series["groups"].sum { |g| g[kind].sum(&:to_i) }
      assert_equal body["totals"][kind], listed + series["rest"][kind].sum(&:to_i), kind
    end
  end

  def test_the_activity_by_size_puts_an_unknown_figure_last
    usage(1, session: "small", output: 1)
    usage(2, session: "big", output: 100)
    usage(3, session: "unknown", output: nil)
    usage(4, session: "messages", output: 2, messages: 50)
    ids = ->(q) { list(q)[1]["entries"].map { |e| e["session_id"] } }
    assert_equal %w[small big unknown messages], ids.call("")
    assert_equal %w[small big unknown messages], ids.call("?order=recent")
    assert_equal %w[big messages small unknown], ids.call("?order=top")
    assert_equal "messages", ids.call("?order=top&metric=messages").first
    assert_equal %w[big], ids.call("?order=top&limit=1")
    assert_equal 400, list("?order=biggest")[0]
  end

  def test_a_session_is_grouped_and_filtered_by_its_id_with_its_subagents
    usage(1, session: "id1", tmux: "by_one")
    usage(2, session: "id1", agent: "a1", role: "qa", tmux: "by_one")
    usage(3, session: "id2", tmux: "by_one", output: 7)
    usage(4, session: "id3", tmux: nil, output: 3)
    _, body = summary("?group_by=session")
    assert_equal([["id1", "by_one", 200], ["id2", "by_one", 7], ["id3", nil, 3]],
                 body["groups"].map { |g| g.values_at("key", "label", "output") })
    assert_equal 200, total("?session=id1")
    assert_equal 2, list("?session=id1")[1]["total"]
    assert_nil summary("?session=id1")[1]["unmeasured"]
  end

  def test_none_is_the_rows_where_a_dimension_is_not_known
    usage(1, session: "a", type: nil, project: nil, column: nil, output: 1)
    usage(1, session: "b", card: @card, output: 10)
    usage(1, session: "c", output: 100)
    assert_equal 1, total("?none=type")
    assert_equal 1, total("?none=project,column")
    assert_equal 101, total("?none=card")
    assert_equal 2, list("?none=card")[1]["total"]
    %w[none=model none= none=type&type=worker none=card&card=1 none=type,nope].each do |q|
      assert_equal 400, summary("?#{q}")[0], q
      assert_equal 400, list("?#{q}")[0], q
    end
    assert_equal %w[type project column card], summary[1]["filters"]["none"]
    assert_equal %w[project card], summary("?project=o%2Fr")[1]["filters"]["none"], "its own filter is not applied"
  end

  def test_each_filter_list_has_every_filter_but_its_own
    usage(1, session: "a", type: "lead", project: "p1", model: "m1")
    usage(1, session: "b", type: "worker", project: "p2", model: "m2", card: @card)
    _, body = summary("?project=p2&type=worker")
    filters = body["filters"]
    assert_equal %w[worker], filters["types"]
    assert_equal %w[p2], filters["projects"]
    _, one = summary("?project=p1")
    assert_equal [%w[lead], %w[p1 p2], %w[m1], []], one["filters"].values_at("types", "projects", "models", "cards")
    _, card = summary("?card=#{@card}")
    assert_equal [{ "id" => @card, "title" => "a card" }], card["filters"]["cards"], "its own filter is not applied"
  end

  def test_a_card_is_named_by_its_title_and_one_on_hold_is_never_named
    held = Busyyaks::Kanban.store(@db).create(slug: "o/r", title: "a secret title", by: "op")
    @db[:cards].where(id: held).update(on_hold_at: 5)
    usage(1, session: "a", card: @card)
    usage(2, session: "b", card: held, output: 7)
    _, body = summary("?group_by=card")
    assert_equal([[@card, "a card", "o/r"], [nil, nil, nil]],
                 body["groups"].map { |g| g.values_at("key", "label", "project") })
    assert_equal ["a card", nil], list[1]["entries"].map { |e| e["card_title"] }
    assert_equal [{ "id" => @card, "title" => "a card" }], body["filters"]["cards"]
    ["/api/usage", "/api/usage/summary?group_by=card"].each do |path|
      fetch(path)
      assert_equal 200, last_response.status, path
      refute_includes last_response.body, "secret", path
    end
  end

  def test_the_card_list_is_the_100_with_the_newest_activity
    kanban = Busyyaks::Kanban.store(@db)
    cards = Array.new(101) { |i| kanban.create(slug: "o/r", title: "c#{i}", by: "op") }
    cards.each_with_index { |id, i| usage(0, session: "s#{i}", card: id, at: NOW - 1000 + i) }
    got = summary[1]["filters"]["cards"].map { |c| c["id"] }
    assert_equal cards.reverse.first(100), got
  end

  def test_active_minutes_are_the_distinct_agent_minutes
    usage(1, session: "a")
    usage(1, session: "a", model: "m-small")
    usage(1, session: "a", agent: "a1")
    usage(2, session: "a")
    _, body = summary("?group_by=model")
    assert_equal 3, body["totals"]["active_minutes"]
    assert_equal({ "m-big" => 3, "m-small" => 1 }, body["groups"].to_h { |g| [g["key"], g["active_minutes"]] })
  end

  def test_the_window_before_is_compared_only_when_the_history_covers_it
    usage(1, output: 100)
    usage(30, output: 40)
    usage(30, session: "other", project: "p2", output: 1000)
    assert_nil summary[1]["previous"], "the oldest row is 30 h old: the 24..48 h window is not covered"
    assert_equal NOW - (30 * 3600) + 60, summary[1]["first_at"]
    usage(50, output: 9)
    _, body = summary("?project=o%2Fr")
    previous = body["previous"]
    assert_equal [NOW - (48 * 3600), NOW - (24 * 3600), 40, 1],
                 [previous["since"], previous["until"], previous["totals"]["output"], previous["totals"]["sessions"]]
    assert_equal body["totals"].keys, previous["totals"].keys
  end

  def test_the_window_before_a_range_is_as_long_as_the_range
    usage(0, at: midnight(-5), output: 1)
    usage(0, session: "a", at: midnight(-3), output: 10)
    usage(0, session: "b", at: midnight(-2), output: 100)
    _, body = summary("?from=#{day(-2)}&to=#{day(-1)}")
    assert_equal [midnight(-4), midnight(-2), 10], body["previous"].values_at("since", "until").push(
      body["previous"]["totals"]["output"],
    )
  end

  def test_a_range_that_has_not_ended_has_no_window_before
    usage(0, at: midnight(-9), output: 1)
    usage(0, session: "a", at: midnight(-1), output: 10)
    refute_nil summary("?from=#{day(-1)}&to=#{day(-1)}")[1]["previous"]
    ["from=#{day(-1)}&to=#{day(0)}", "from=#{day(0)}&to=#{day(2)}"].each do |query|
      assert_nil summary("?#{query}")[1]["previous"], query
    end
  end

  def test_an_empty_table_has_no_first_record
    assert_equal [nil, nil], summary[1].values_at("first_at", "previous")
  end
end
