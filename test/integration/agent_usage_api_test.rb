# frozen_string_literal: true

require "test_helper"
require "rack/test"

# GET /api/usage (the activity entries) and GET /api/usage/summary (the window in figures, grouped by type, column,
# project, card or model): every filter, every group, a count nobody could read is null in every sum, a card on hold is
# not named, the sessions whose CLI writes no usage are listed apart. On both databases.
class AgentUsageApiTest < Minitest::Test
  include DBReset
  include Rack::Test::Methods
  include HanamiApp
  include SignIn

  NOW = 1_800_000_000

  def setup
    super
    @db = Hanami.app["db.gateway"].connection
    sign_in
    store.upsert_project(slug: "o/r", path: "/nonexistent/o/r", remote: nil, branch: "main", own: true, last_commit_at: 1,
                         commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
    @card = Busyyaks::Kanban.store(@db).create(slug: "o/r", title: "a card", by: "op")
  end

  # age_h hours before NOW (+ a minute offset)
  def usage(age_h, session: "s1", agent: "", model: "m-big", type: "worker", project: "o/r", card: nil, column: "Doing",
            role: nil, input: 10, output: 100, cache_read: 1000, cache_write: 5, messages: 2, tools: 1)
    at = NOW - (age_h * 3600) + 60
    @db[:agent_usage].insert(session_id: session, agent_id: agent, model: model, at: at, last_at: at + 30, role: role,
                             session: "by_#{session}", socket: "default", project_slug: project, type_key: type, card_id: card,
                             column_label: column, input_tokens: input, output_tokens: output, cache_read_tokens: cache_read,
                             cache_write_tokens: cache_write, messages: messages, tool_calls: tools)
  end

  def get_json(path)
    Busyyaks::Clock.stub(:epoch, NOW) { get path, {}, "HTTP_ACCEPT" => "application/json" }
    [last_response.status, JSON.parse(last_response.body)]
  end

  def summary(query = "") = get_json("/api/usage/summary#{query}")
  def list(query = "") = get_json("/api/usage#{query}")

  def seed
    usage(1, session: "s1", card: @card, column: "Doing")
    usage(2, session: "s1", card: @card, column: "Doing", model: "m-small", output: 50)
    usage(3, session: "s2", type: "lead", project: "o/x", column: "Backlog", output: 300)
    usage(4, session: "s1", agent: "a1", role: "qa", output: 20, column: "Doing", card: @card)
    usage(5, session: "s1", agent: "a2", output: 10, column: "Doing", card: @card)
    usage(30, session: "s3", output: 999) # outside 24 h
  end

  def test_an_empty_window_has_no_figures_not_zeros
    status, body = summary
    assert_equal 200, status
    assert_equal [24, "type", 30, [], 0], body.values_at("hours", "group_by", "retention_days", "groups", "more")
    assert_equal [nil, nil, 0], body["totals"].values_at("input", "output", "sessions")
    assert_equal({ "types" => [], "projects" => [], "columns" => [], "models" => [] }, body["filters"])
    assert_equal [200, { "entries" => [], "total" => 0 }], list
  end

  def test_totals_and_groups_by_type_with_subagents_apart
    seed
    _, body = summary
    assert_equal [480, 2], body["totals"].values_at("output", "sessions")
    got = body["groups"].to_h { |g| [g["key"], g.values_at("output", "sessions", "share")] }
    assert_equal({ "lead" => [300, 1, 0.625], "worker" => [150, 1, 0.3125], "subagent:qa" => [20, 1, 0.0417],
                   "subagent" => [10, 1, 0.0208], }, got)
    assert_equal %w[lead worker subagent:qa subagent], body["groups"].map { |g| g["key"] }, "most output first"
    assert_equal({ "types" => %w[lead subagent subagent:qa worker], "projects" => %w[o/r o/x],
                   "columns" => %w[Backlog Doing], "models" => %w[m-big m-small], }, body["filters"])
  end

  def test_every_group_by
    seed
    { "column" => { "Doing" => 180, "Backlog" => 300 }, "project" => { "o/r" => 180, "o/x" => 300 },
      "model" => { "m-big" => 430, "m-small" => 50 }, "card" => { @card => 180, nil => 300 }, }.each do |by, expected|
      status, body = summary("?group_by=#{by}")
      assert_equal 200, status, by
      assert_equal expected, body["groups"].to_h { |g| [g["key"], g["output"]] }, by
    end
  end

  def test_every_filter
    seed
    one = ->(q) { summary(q)[1].dig("totals", "output") }
    assert_equal 150, one.call("?type=worker")
    assert_equal 20, one.call("?type=subagent:qa")
    assert_equal 10, one.call("?type=subagent")
    assert_equal 300, one.call("?project=o%2Fx")
    assert_equal 300, one.call("?column=Backlog")
    assert_equal 180, one.call("?card=#{@card}")
    assert_equal 50, one.call("?model=m-small")
    assert_equal 100, one.call("?type=worker&project=o%2Fr&column=Doing&card=#{@card}&model=m-big")
    assert_nil one.call("?type=nobody")
    assert_equal 1479, one.call("?hours=2160"), "the 30 hour old row is inside 90 days"
    assert_equal 100, one.call("?hours=1")
  end

  def test_a_count_nobody_could_read_is_left_out_of_the_sum_and_counted_as_unread
    usage(1, session: "s1")
    usage(2, session: "s1", model: "m-small", input: nil, cache_read: nil, messages: nil)
    usage(3, session: "s2", model: "m-small", input: nil, cache_read: nil, messages: nil)
    _, body = summary
    assert_equal [10, 300, 1000, 15, 2, 3, 2],
                 body["totals"].values_at("input", "output", "cache_read", "cache_write", "messages", "tool_calls", "unread")
    _, models = summary("?group_by=model")
    by_model = models["groups"].to_h { |g| [g["key"], g.values_at("input", "output", "unread", "share")] }
    assert_equal({ "m-big" => [10, 100, 0, 0.3333], "m-small" => [nil, 200, 2, 0.6667] }, by_model,
                 "an unread count never blanks the rest: the output that was read keeps its share")
    entries = list[1]["entries"].to_h { |e|
 [[e["session_id"], e["model"]], e.values_at("input", "cache_read", "messages", "unread")] }
    assert_equal({ %w[s1 m-big] => [10, 1000, 2, 0], %w[s1 m-small] => [nil, nil, nil, 1],
                   %w[s2 m-small] => [nil, nil, nil, 1], }, entries)
    small = models["series"]["groups"].find { |g| g["key"] == "m-small" }
    assert_equal [2, nil, 200], [small["unread"].sum, small["input"].compact.sum.then { |v|
 v.zero? ? nil : v }, small["output"].sum,]
    assert_equal 0, models["series"]["groups"].find { |g| g["key"] == "m-big" }["unread"].sum
  end

  Launcher = Struct.new(:answer) do
    def raw(_req)
      raise answer if answer.is_a?(Exception)

      answer
    end
  end

  def row(**over)
    { "session_id" => "s9", "agent_id" => "", "model" => "m-big", "minute" => NOW - 600, "last_at" => NOW - 570, "role" => nil,
      "input" => 3, "output" => 40, "cache_read" => 900, "cache_write" => 7, "messages" => 2, "tool_calls" => 1,
      "session" => "by_s9", "socket" => "default", }.merge(over.transform_keys(&:to_s))
  end

  def pass(answer, at: NOW, db: @db)
    kb = Busyyaks::Kanban.store(db)
    u = Busyyaks::AgentUsage.new(db: db, boards: ->(slug) { kb.board_of(slug) }, cards: -> { kb.cards }, retention_days: 30,
                                 launcher: Launcher.new(answer))
    Busyyaks::Clock.stub(:epoch, at) { u.sync }
  end

  def good(rows = [row], generated_at: NOW) = { "ok" => true, "generated_at" => generated_at, "rows" => rows }
  def read = summary[1]["read"]

  def test_no_pass_yet_is_null_and_every_pass_is_read_back_with_its_error
    assert_nil read
    pass(good)
    assert_equal({ "last_at" => NOW, "ok_at" => NOW, "generated_at" => NOW, "error" => nil }, read)
  end

  def test_a_launcher_that_is_down_or_refuses_is_recorded_without_a_path_and_the_last_good_read_stays
    pass(good, at: NOW - 600)
    pass(Busyyaks::LauncherClient::Unavailable.new("launcher not reachable at /run/user/1000/by.sock: Errno::ENOENT"),
at: NOW - 300)
    r = read
    assert_equal [NOW - 300, NOW - 600, NOW], r.values_at("last_at", "ok_at", "generated_at")
    assert_equal "launcher not reachable at <path>: Errno::ENOENT", r["error"]
    pass({ "ok" => false, "error" => "usage unreadable (/home/x/.local/state/usage.json): Errno::ENOENT" }, at: NOW)
    assert_equal ["usage unreadable (<path>): Errno::ENOENT", NOW - 600], read.values_at("error", "ok_at")
    assert_equal 1, list[1]["entries"].size, "the rows of the last good read are still shown, beside the failure"
  end

  def test_a_stale_collector_file_is_a_failed_read_whose_rows_are_still_stored
    r = pass(good(generated_at: NOW - 1000))
    assert_equal [1, "the collector's usage file is 16 min old"], [r[:stored], r[:error]]
    assert_equal [nil, "the collector's usage file is 16 min old"], read.values_at("ok_at", "error")
    assert_equal 1, list[1]["entries"].size
    pass(good(generated_at: NOW - 299))
    assert_equal [NOW, nil], read.values_at("ok_at", "error"), "within the limit it is a read"
  end

  def test_a_refused_row_is_recorded_beside_a_read_that_stored_the_others
    pass(good([row, row("output" => -1)]))
    assert_equal [NOW, "1 row(s) refused as malformed"], read.values_at("ok_at", "error")
  end

  def test_a_rolled_back_write_is_recorded_and_the_next_clean_pass_recovers
    pass(good, at: NOW - 600)
    @db.stub(:transaction, ->(*) { raise Sequel::DatabaseError, "disk full at /var/lib/x" }) do
      r = pass(good([row("model" => "m-two")]), at: NOW - 300)
      assert_match(/Sequel::DatabaseError/, r[:error])
    end
    r = read
    assert_equal [NOW - 300, NOW - 600, "Sequel::DatabaseError: disk full at <path>"], r.values_at("last_at", "ok_at", "error")
    assert_equal ["m-big"], @db[:agent_usage].select_map(:model), "nothing of the failed pass was stored"
    pass(good([row("model" => "m-two")]), at: NOW)
    assert_equal [NOW, nil], read.values_at("ok_at", "error")
    assert_equal %w[m-big m-two], @db[:agent_usage].select_map(:model).sort
  end

  def test_a_card_on_hold_is_not_named_and_a_missing_card_either
    held = Busyyaks::Kanban.store(@db).create(slug: "o/r", title: "held", by: "op")
    open = Busyyaks::Kanban.store(@db).create(slug: "o/r", title: "open", by: "op")
    @db[:cards].where(id: held).update(on_hold_at: 5)
    usage(1, session: "s1", card: held)
    usage(2, session: "s2", card: open)
    usage(3, session: "s3", card: 999_999)
    _, body = summary("?group_by=card")
    assert_equal({ nil => 200, open => 100 }, body["groups"].to_h { |g| [g["key"], g["output"]] })
    assert_equal [open], list[1]["entries"].filter_map { |e| e["card"] }
    assert_equal [200, []], summary("?card=#{held}").then { |s, b| [s, b["groups"]] }
  end

  def test_the_series_is_hourly_up_to_48_hours_then_daily_and_zero_means_nothing_ran
    usage(1)
    usage(1, model: "m-small", output: 25)
    usage(3)
    _, body = summary
    s = body["series"]
    assert_equal 3600, s["bucket_seconds"]
    assert_equal 25, s["buckets"].size
    group = s["groups"].first
    assert_equal "worker", group["key"]
    assert_equal [125, 100, 0], [group["output"][-2], group["output"][-4], group["output"][-3]]
    _, week = summary("?hours=168")
    assert_equal [86_400, 8], [week["series"]["bucket_seconds"], week["series"]["buckets"].size]
    assert_equal 225, week["series"]["groups"].first["output"].sum
  end

  def test_two_entries_with_an_equal_last_at_keep_the_documented_order
    usage(1, session: "b", agent: "z", model: "m")
    usage(1, session: "b", agent: "", model: "m2")
    usage(1, session: "b", agent: "", model: "m1")
    usage(1, session: "a", agent: "", model: "m")
    order = list("?limit=500")[1]["entries"].map { |e| e.values_at("session_id", "agent_id", "model") }
    assert_equal [["a", "", "m"], ["b", "", "m1"], ["b", "", "m2"], ["b", "z", "m"]], order,
                 "last_at newest first, then session, agent, model"
  end

  def test_an_absent_limit_returns_50_of_51_entries_with_the_total
    51.times { |i| usage(1, session: format("s%02d", i)) }
    _, body = list
    assert_equal [50, 51], [body["entries"].size, body["total"]]
    assert_equal 51, list("?limit=500")[1]["entries"].size
  end

  def test_the_series_counts_the_groups_that_are_not_listed_so_it_adds_up_to_the_totals
    52.times { |i|
 usage(i.zero? ? 5 : 1 + (i % 3), session: "s#{i}", project: "p#{i}", output: 10 + i, input: i.zero? ? nil : 3) }
    usage(2, session: "s9", project: "p9", output: 1, input: nil)
    status, body = summary("?group_by=project")
    assert_equal 200, status
    assert_operator body["more"], :>, 0
    series = body["series"]
    rest = series["rest"] || Hash.new([])
    %w[input output cache_read cache_write].each do |kind|
      listed = series["groups"].sum { |g| g[kind].sum(&:to_i) }
      assert_equal body["totals"][kind], listed + rest[kind].sum(&:to_i), kind
    end
    unread = series["groups"].sum { |g| g["unread"].sum } + rest["unread"].sum
    assert_equal body["totals"]["unread"], unread
    assert_equal series["buckets"].size, rest["output"].size
    assert_includes rest["input"], nil, "rows ran in a bucket but none had the count"
    assert_includes rest["output"], 0, "0 = nothing ran"
  end

  def test_the_rest_is_null_when_every_group_is_listed
    50.times { |i| usage(1, session: "s#{i}", project: "p#{i}") }
    _, body = summary("?group_by=project")
    assert_equal [0, nil], [body["more"], body["series"]["rest"]]
    assert_nil summary("?group_by=model")[1]["series"]["rest"]
  end

  def test_a_48_hour_window_is_hourly_and_a_49_hour_one_daily
    usage(1)
    assert_equal 3600, summary("?hours=47")[1]["series"]["bucket_seconds"]
    assert_equal 3600, summary("?hours=48")[1]["series"]["bucket_seconds"]
    assert_equal 86_400, summary("?hours=49")[1]["series"]["bucket_seconds"]
  end

  def test_the_unmeasured_sessions_are_the_ones_whose_launcher_writes_no_usage
    doc = Busyyaks::AgentSettings.current(@db)[:doc]
    other = doc.merge("launchers" => doc["launchers"] + [{ "key" => "hermes_l", "label" => "h", "kind" => "hermes",
                                                           "command" => "hermes", "args" => [], "via_shell" => false, }])
    @db[:agent_settings].insert(doc: JSON.generate(other), author: "t", created_at: 1)
    base = { project_slug: "o/r", launcher_key: "hermes_l", agent_name: "h", launched_by: "op", socket: "default",
type_key: "worker", }
    @db[:agent_sessions].insert(base.merge(session: "by_h1", launched_at: NOW - 3600))
    @db[:agent_sessions].insert(base.merge(session: "by_h2", launched_at: NOW - (100 * 3600), ended_at: NOW - (99 * 3600)))
    @db[:agent_sessions].insert(base.merge(session: "by_c", launcher_key: "fullclaude", launched_at: NOW - 3600))
    _, body = summary
    assert_equal [{ "launcher" => "hermes_l", "sessions" => 1 }], body["unmeasured"]
    assert_nil summary("?model=m")[1]["unmeasured"], "a model filter cannot be applied to a session with no usage"
    assert_equal [], summary("?type=subagent:qa")[1]["unmeasured"]
    @db[:agent_sessions].insert(base.merge(session: "by_h3", launched_at: NOW - 3600, project_slug: "o/x", type_key: "lead"))
    @db[:agent_sessions].insert(base.merge(session: "by_h4", launched_at: NOW - 3600))
    count = ->(q) { summary(q)[1]["unmeasured"]&.sum { |u| u["sessions"] } }
    assert_equal [3, 1, 2], [count.call(""), count.call("?type=lead"), count.call("?type=worker")], "the type filter narrows it"
    assert_equal [2, 1], [count.call("?project=o/r"), count.call("?project=o/x")], "the project filter narrows it"
  end

  def test_the_activity_is_one_entry_per_session_card_column_and_model_newest_first_and_pages
    seed
    status, body = list("?hours=24")
    assert_equal 200, status
    assert_equal 5, body["entries"].size
    assert_equal %w[s1 s1 s1 s1 s2].sort, body["entries"].map { |e| e["session_id"] }.sort
    first = body["entries"].first
    assert_equal ["s1", "", "worker", "o/r", @card, "Doing", "m-big", 100, "by_s1"],
                 first.values_at("session_id", "agent_id", "type", "project", "card", "column", "model", "output", "session")
    assert_equal [NOW - 3600 + 60, NOW - 3600 + 90], first.values_at("first_at", "last_at")
    assert_equal body["entries"].map { |e| e["last_at"] }.sort.reverse, body["entries"].map { |e| e["last_at"] }
    assert_equal 5, body["total"]
    _, two = list("?hours=24&limit=2")
    assert_equal [2, 5], [two["entries"].size, two["total"]], "total counts the entries matching, not the page"
    assert_equal two["entries"], list("?hours=24&limit=500")[1]["entries"].first(2), "a longer list begins with the shorter one"
    assert_equal [1, 1], list("?hours=24&type=lead").then { |_, b| [b["entries"].size, b["total"]] }
    assert_equal [4, 4], list("?hours=24&project=o/r").then { |_, b| [b["entries"].size, b["total"]] }
    assert_equal [1, 4], list("?hours=24&project=o/r&limit=1").then { |_, b| [b["entries"].size, b["total"]] }
    assert_equal [4, 6], [list("?hours=24&card=#{@card}")[1]["total"], list("?limit=1")[1]["total"]]
  end

  def test_an_entry_that_runs_between_two_requests_is_listed_exactly_once_in_the_longer_list
    seed
    _, before = list("?limit=2")
    older = list("?limit=500")[1]["entries"].last
    @db[:agent_usage].where(session_id: older["session_id"], agent_id: older["agent_id"], model: older["model"])
                     .update(last_at: NOW - 10)
    _, after = list("?limit=4")
    keys = after["entries"].map { |e| e.values_at("session_id", "agent_id", "model") }
    assert_equal keys.uniq, keys, "never shown twice"
    assert_equal older["session_id"], after["entries"].first["session_id"], "it moved to the top"
    assert_equal 6, list("?limit=500")[1]["entries"].size
    assert_equal 2, before["entries"].size
  end

  def test_equal_last_at_values_keep_one_order
    4.times { |i| usage(1, session: "t#{i}", model: "m") }
    runs = Array.new(3) { list("?limit=500")[1]["entries"].map { |e| e["session_id"] } }
    assert_equal [runs.first] * 3, runs
    assert_equal runs.first.first(2), list("?limit=2")[1]["entries"].map { |e| e["session_id"] }
  end

  def test_the_limit_is_1_to_500_and_an_offset_is_not_a_parameter
    assert_equal 200, list("?limit=500")[0]
    assert_equal 400, list("?limit=501")[0]
    seed
    assert_equal list("?limit=2")[1], list("?limit=2&offset=1")[1]
  end

  def test_bad_values_are_400_and_a_down_database_is_503
    ["hours=0", "hours=2161", "hours=x", "type=a%20b", "type=subagent:", "type=Subagent%3AQA%21", "card=0", "card=x",
     "project=", "model=#{'a' * 201}", "group_by=nothing", "limit=0", "limit=501",].each do |q|
      assert_equal 400, summary("?#{q}")[0], q if %w[hours type card project model group_by].include?(q.split("=").first)
      assert_equal 400, list("?#{q}")[0], q unless q.start_with?("group_by")
    end
    Busyyaks::AgentUsageQuery.stub(:rows, ->(*) { raise Sequel::DatabaseConnectionError, "down" }) do
      assert_equal 503, summary[0]
      assert_equal 503, list[0]
    end
  end
end
