# frozen_string_literal: true

require "test_helper"
require "busyyaks/agent_usage"

# the notifier stores each agent session's usage rows as the launcher answers them — idempotent, the counts
# updated by later passes, the attribution (project, type, card, column NAME) fixed when a row is first stored, an unreadable
# count NULL, a failed read changing nothing, old rows pruned.
class AgentUsageTest < Minitest::Test
  include DBReset
  include HanamiDb

  NOW = 1_800_000_000
  MIN = NOW - 3600 # the minute the rows are in
  SID = "0a1b2c3d-0000-4000-8000-000000000001"

  Launcher = Struct.new(:answer, :asked) do
    def raw(req)
      (self.asked ||= []) << req
      raise Busyyaks::LauncherClient::Unavailable, "launcher not reachable" if answer == :down

      answer
    end
  end

  def kb = Busyyaks::Kanban.store(db)

  def setup
    super
    store.upsert_project(slug: "o/r", path: "/nonexistent/o/r", remote: nil, branch: "main", own: true, last_commit_at: 1,
                         commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
    @card = kb.create(slug: "o/r", title: "c", by: "op")
    @label = kb.board_of("o/r").label(kb.card!(@card)[:column])
    @session = db[:agent_sessions].insert(session: "by_w", socket: "default", project_slug: "o/r", type_key: "worker",
                                          launcher_key: "x", agent_name: "worker-w", launched_by: "op", launched_at: MIN - 600)
    db[:cards].where(id: @card).update(owner_session: "by_w", owner_socket: "default")
  end

  def row(**over)
    { "session_id" => SID, "agent_id" => "", "model" => "m-big", "minute" => MIN, "last_at" => MIN + 30, "role" => nil,
      "input" => 3, "output" => 40, "cache_read" => 900, "cache_write" => 7, "messages" => 2, "tool_calls" => 1,
      "session" => "by_w", "socket" => "default", }.merge(over.transform_keys(&:to_s))
  end

  def usage(launcher, retention: 30)
    Busyyaks::AgentUsage.new(db: db, boards: ->(slug) { kb.board_of(slug) }, cards: -> { kb.cards },
                             retention_days: retention, launcher: launcher)
  end

  def sync(rows, **) = usage(Launcher.new({ "ok" => true, "generated_at" => NOW, "rows" => rows }), **).sync
  def stored = db[:agent_usage].order(:id).all

  def test_a_row_is_stored_once_its_counts_updated_and_nothing_stored_twice
    Busyyaks::Clock.stub(:epoch, NOW) do
      assert_equal({ stored: 1, error: nil }, sync([row]))
      assert_equal({ stored: 0, error: nil }, sync([row]), "the same row again changes nothing")
      assert_equal({ stored: 1, error: nil }, sync([row("output" => 55, "messages" => 3, "last_at" => MIN + 50)]))
    end
    r = stored.first
    assert_equal 1, stored.size
    assert_equal [3, 55, 900, 7, 3, 1, MIN + 50], r.values_at(:input_tokens, :output_tokens, :cache_read_tokens,
                                                             :cache_write_tokens, :messages, :tool_calls, :last_at)
    assert_equal ["o/r", "worker", @card, @label, "by_w", "default"],
                 r.values_at(:project_slug, :type_key, :card_id, :column_label, :session, :socket)
  end

  def test_an_unreadable_count_is_null_never_zero
    Busyyaks::Clock.stub(:epoch, NOW) { sync([row("input" => nil, "tool_calls" => nil)]) }
    assert_equal [nil, 40, nil], stored.first.values_at(:input_tokens, :output_tokens, :tool_calls)
  end

  def test_the_next_pass_asks_from_before_the_newest_line_stored_and_the_first_asks_for_everything
    Busyyaks::Clock.stub(:epoch, NOW) do
      l = Launcher.new({ "ok" => true, "generated_at" => NOW, "rows" => [row] })
      usage(l).sync
      usage(l).sync
      assert_equal [0, MIN + 30 - Busyyaks::AgentUsage::OVERLAP_S], l.asked.map { |r| r[:since] }
      assert_equal "usage", l.asked.first[:op]
    end
  end

  def test_a_failed_read_changes_nothing_and_says_why
    Busyyaks::Clock.stub(:epoch, NOW) do
      assert_equal({ stored: 0, error: "launcher not reachable" }, usage(Launcher.new(:down)).sync)
      assert_equal({ stored: 0, error: "no usage file" },
usage(Launcher.new({ "ok" => false, "error" => "no usage file" })).sync)
      r = usage(Launcher.new({ "ok" => true, "generated_at" => NOW, "rows" => "x" })).sync
      assert_match(/TypeError/, r[:error])
    end
    assert_empty stored
  end

  def test_a_malformed_row_is_refused_and_counted_the_others_stored
    Busyyaks::Clock.stub(:epoch, NOW) do
      r = sync([row, row("model" => ""), row("output" => -1), "x", row("agent_id" => "a1", "role" => "qa")])
      assert_equal [2, "3 row(s) refused as malformed"], [r[:stored], r[:error]]
    end
    assert_equal ["", "a1"], stored.map { |x| x[:agent_id] }.sort
  end

  def test_a_row_from_the_future_or_with_a_count_beyond_the_column_is_refused_and_the_good_one_beside_it_stored
    tol = Busyyaks::AgentUsage::FUTURE_TOLERANCE_S
    bad = [row("model" => "future", "minute" => NOW + 86_400, "last_at" => NOW + 86_400),
           row("model" => "far", "minute" => MIN, "last_at" => NOW + tol + 1),
           row("model" => "zero", "minute" => 0, "last_at" => 0),
           row("model" => "backwards", "minute" => MIN + 60, "last_at" => MIN),
           row("model" => "huge", "output" => (2**31)), row("model" => "huge2", "input" => 2**40),]
    Busyyaks::Clock.stub(:epoch, NOW) do
      edge = row("model" => "edge", "output" => (2**31) - 1, "last_at" => NOW + tol, "minute" => NOW)
      launcher = Launcher.new({ "ok" => true, "generated_at" => NOW, "rows" => [*bad, row, edge] })
      r = usage(launcher).sync
      assert_equal [2, "#{bad.size} row(s) refused as malformed"], [r[:stored], r[:error]]
      usage(launcher).sync
      assert_equal [0, NOW + tol - Busyyaks::AgentUsage::OVERLAP_S], launcher.asked.map { |q| q[:since] },
                   "the next pass still asks from the newest good line, not from a refused one"
    end
    assert_equal %w[edge m-big], stored.map { |x| x[:model] }.sort
  end

  # a launcher that answers like the real one: only the rows whose last line is at or after `since`
  SinceLauncher = Struct.new(:rows, :asked) do
    def raw(req)
      (self.asked ||= []) << req
      { "ok" => true, "generated_at" => AgentUsageTest::NOW, "rows" => rows.select { |r| r["last_at"] >= req[:since] } }
    end
  end

  def test_a_late_line_inside_the_overlap_is_picked_up_by_the_next_pass
    late = row("model" => "m-late", "minute" => MIN - 120, "last_at" => MIN - 100)
    l = SinceLauncher.new([row])
    u = usage(l)
    Busyyaks::Clock.stub(:epoch, NOW) { u.sync }
    l.rows = [row, late] # the collector wrote it after the first pass
    Busyyaks::Clock.stub(:epoch, NOW) { u.sync }
    assert_equal %w[m-big m-late], stored.map { |r| r[:model] }.sort, "the next pass asked from before the newest line"
  end

  def test_a_row_without_a_role_never_erases_the_role_already_known
    Busyyaks::Clock.stub(:epoch, NOW) do
      sync([row("agent_id" => "a1", "role" => "qa")])
      sync([row("agent_id" => "a1", "role" => nil, "output" => 99, "last_at" => MIN + 40)])
    end
    assert_equal ["qa", 99], stored.first.values_at(:role, :output_tokens)
  end

  def test_a_row_past_the_retention_is_not_stored_even_when_the_prune_does_not_run_in_that_pass
    day = Busyyaks::AgentUsage::DAY
    old = row("model" => "old", "minute" => NOW - (3 * day), "last_at" => NOW - (3 * day) + 5)
    l = Launcher.new({ "ok" => true, "generated_at" => NOW, "rows" => [row] })
    u = usage(l, retention: 2)
    at = ->(mono) { Busyyaks::Clock.stub(:monotonic, mono) { Busyyaks::Clock.stub(:epoch, NOW) { u.sync } } }
    at.call(1000) # the pass that prunes
    l.answer = { "ok" => true, "generated_at" => NOW, "rows" => [old] }
    assert_equal 0, at.call(1010)[:stored], "no prune ran in this pass"
    assert_equal ["m-big"], stored.map { |r| r[:model] }
  end

  def test_the_column_is_the_one_at_the_end_of_the_minute_a_move_inside_it_counts_and_one_at_its_end_does_not
    db[:card_activity].insert(card_id: @card, kind: "move", body: "A → B", author: "w", created_at: MIN + 30)
    db[:card_activity].insert(card_id: @card, kind: "move", body: "B → C", author: "w", created_at: MIN + 60)
    db[:card_activity].insert(card_id: @card, kind: "move", body: "C → D", author: "w", created_at: MIN + 120)
    Busyyaks::Clock.stub(:epoch, NOW) { sync([row]) }
    assert_equal "B", stored.first[:column_label],
                 "in B once the move inside the minute is done; the move at its end is the first after it"
  end

  def test_a_role_learnt_late_goes_to_every_minute_of_that_subagent
    Busyyaks::Clock.stub(:epoch, NOW) do
      sync([row("agent_id" => "a1", "minute" => MIN - 60), row("agent_id" => "a1")])
      assert_equal [nil, nil], stored.map { |r| r[:role] }
      sync([row("agent_id" => "a1", "role" => "qa", "last_at" => MIN + 40)])
    end
    assert_equal %w[qa qa], stored.map { |r| r[:role] }
  end

  def test_the_attribution_is_fixed_at_the_first_store
    Busyyaks::Clock.stub(:epoch, NOW) do
      sync([row])
      db[:cards].where(id: @card).update(owner_session: nil, owner_socket: nil)
      db[:agent_sessions].where(id: @session).update(type_key: "lead", project_slug: "o/x")
      sync([row("output" => 99, "last_at" => MIN + 55)])
    end
    assert_equal [99, @card, "worker", "o/r"], stored.first.values_at(:output_tokens, :card_id, :type_key, :project_slug)
  end

  def test_the_column_is_the_one_the_card_was_in_at_the_minute_not_now
    board = kb.board_of("o/r")
    now = board.keys.find { |k| k != kb.card!(@card)[:column] }
    db[:cards].where(id: @card).update(column: now)
    db[:card_activity].insert(card_id: @card, kind: "move", body: "Was here → #{board.label(now)}", author: "w",
                              created_at: MIN + 600)
    Busyyaks::Clock.stub(:epoch, NOW) { sync([row]) }
    assert_equal "Was here", stored.first[:column_label]
    # a minute after the last move: the column it is in now
    Busyyaks::Clock.stub(:epoch, NOW) { sync([row("minute" => MIN + 3000, "last_at" => MIN + 3010)]) }
    assert_equal board.label(now), stored.last[:column_label]
  end

  def test_no_card_or_several_cards_or_an_owner_change_after_the_minute_is_no_card
    other = kb.create(slug: "o/r", title: "d", by: "op")
    db[:cards].where(id: other).update(owner_session: "by_w", owner_socket: "default")
    Busyyaks::Clock.stub(:epoch, NOW) { sync([row]) }
    assert_equal [nil, nil, "worker"], stored.last.values_at(:card_id, :column_label, :type_key), "two open cards: none"
    db[:cards].where(id: other).update(owner_session: nil, owner_socket: nil)
    db[:card_activity].insert(card_id: @card, kind: "owner", body: "owner session: by_w", author: "op", created_at: MIN + 10)
    Busyyaks::Clock.stub(:epoch, NOW) { sync([row("model" => "m-two")]) }
    assert_nil stored.last[:card_id], "the owner changed after the minute began"
    Busyyaks::Clock.stub(:epoch, NOW) { sync([row("model" => "m-three", "minute" => MIN + 600, "last_at" => MIN + 610)]) }
    assert_equal @card, stored.last[:card_id], "an owner event before the minute is the owner of it"
  end

  def test_a_finished_card_is_not_the_sessions_open_card
    board = kb.board_of("o/r")
    db[:cards].where(id: @card).update(column: board.one_of_type("done"))
    Busyyaks::Clock.stub(:epoch, NOW) { sync([row]) }
    assert_nil stored.first[:card_id]
  end

  def test_a_reused_session_name_is_attributed_to_the_run_that_held_the_minute
    db[:agent_sessions].where(id: @session).update(ended_at: MIN - 100)
    db[:agent_sessions].insert(session: "by_w", socket: "default", project_slug: "o/y", type_key: "lead", launcher_key: "x",
                               agent_name: "lead-w", launched_by: "op", launched_at: MIN - 50)
    Busyyaks::Clock.stub(:epoch, NOW) do
      sync([row("minute" => MIN - 300, "last_at" => MIN - 290, "model" => "old"), row])
    end
    got = stored.to_h { |r| [r[:model], r.values_at(:type_key, :project_slug)] }
    assert_equal({ "old" => %w[worker o/r], "m-big" => %w[lead o/y] }, got)
  end

  def test_a_row_of_a_session_without_a_record_is_stored_unattributed_and_resolved_when_the_record_exists
    db[:agent_sessions].delete
    Busyyaks::Clock.stub(:epoch, NOW) { sync([row]) }
    assert_equal [nil, nil, nil], stored.first.values_at(:project_slug, :type_key, :card_id)
    db[:agent_sessions].insert(session: "by_w", socket: "default", project_slug: "o/r", type_key: "worker", launcher_key: "x",
                               agent_name: "worker-w", launched_by: "op", launched_at: MIN - 600)
    Busyyaks::Clock.stub(:epoch, NOW) { sync([row("output" => 41, "last_at" => MIN + 40)]) }
    assert_equal ["o/r", "worker", @card], stored.first.values_at(:project_slug, :type_key, :card_id)
  end

  def test_rows_older_than_the_retention_are_pruned_at_most_hourly
    day = Busyyaks::AgentUsage::DAY
    old = row("minute" => NOW - (3 * day), "last_at" => NOW - (3 * day) + 5)
    fresh = row("model" => "new", "minute" => NOW - 60, "last_at" => NOW - 50)
    u = usage(Launcher.new({ "ok" => true, "generated_at" => NOW, "rows" => [old, fresh] }), retention: 2)
    sync_at = ->(mono) { Busyyaks::Clock.stub(:monotonic, mono) { Busyyaks::Clock.stub(:epoch, NOW) { u.sync } } }
    sync_at.call(1000)
    assert_equal ["new"], stored.map { |r| r[:model] }, "a row past the retention is not stored"
    db[:agent_usage].insert(session_id: SID, agent_id: "", model: "ancient", at: NOW - (3 * day), last_at: NOW - (3 * day))
    sync_at.call(1000 + 3599)
    assert_includes stored.map { |r| r[:model] }, "ancient", "pruned at most once an hour"
    sync_at.call(1000 + 3600)
    assert_equal ["new"], stored.map { |r| r[:model] }
  end

  def test_the_retention_is_one_to_3650_days
    [nil, 0, 3651, "30", 1.5].each { |bad| assert_raises(Busyyaks::AgentUsage::Invalid) { Busyyaks::AgentUsage.retention_days!("retention_days" => bad) } }
    assert_raises(Busyyaks::AgentUsage::Invalid) { Busyyaks::AgentUsage.retention_days!({}) }
    assert_equal 3650, Busyyaks::AgentUsage.retention_days!("retention_days" => 3650)
  end
end
