# frozen_string_literal: true

require "test_helper"
require "busyyaks/comment_metrics"

# the notifier sets each agent comment's run metrics as the launcher answers them — a changed value only,
# never an operator's comment, an id this board has no comment for skipped; a failed read changes nothing.
class CommentMetricsTest < Minitest::Test
  include DBReset
  include HanamiDb

  M = { "model" => "m-big", "input_tokens" => 8, "output_tokens" => 90, "cache_read_tokens" => 200,
        "cache_write_tokens" => 20, "duration_ms" => 10_000, "tool_calls" => 2, "cost_usd" => nil, }.freeze

  Launcher = Struct.new(:answer) do
    def raw(req)
      raise ArgumentError, req.inspect unless req == { op: "comment_metrics" }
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
    @agent = kb.comment(@card, body: "done", author: "worker-a")
    @op = kb.comment(@card, body: "mine", author: "op", operator: true)
  end

  # the collector's read of a comment: its metrics + the card and author its kanban_comment call named
  def call_read(m = M, card: @card, author: "worker-a") = m.merge("card_id" => card, "author" => author)
  def sync(answer) = Busyyaks::CommentMetrics.sync(kb, db, launcher: Launcher.new(answer))
  def metrics(id) = kb.activity_json(kb.comment!(id))[:metrics]

  def test_sets_an_agents_comment_once_and_skips_the_rest
    read = { @agent.to_s => call_read, @op.to_s => call_read(author: "op"), "999999" => call_read, "x" => call_read }
    assert_equal({ set: 1, error: nil }, sync({ "ok" => true, "metrics" => read }))
    assert_equal M, metrics(@agent)
    assert_nil metrics(@op), "an operator's comment never carries one"
    assert_equal({ set: 0, error: nil }, sync({ "ok" => true, "metrics" => read }), "unchanged: not written again")
    grown = M.merge("output_tokens" => 120)
    assert_equal({ set: 1, error: nil }, sync({ "ok" => true, "metrics" => { @agent.to_s => call_read(grown) } }))
    assert_equal 120, metrics(@agent)["output_tokens"]
  end

  # a comment id is one database's: a run whose call named another card or author (another deployment's comment of the
  # same id) is never set here
  def test_a_run_of_another_card_or_author_is_never_set
    other = { @agent.to_s => call_read(card: @card + 1) }
    assert_equal({ set: 0, error: nil }, sync({ "ok" => true, "metrics" => other }))
    assert_equal({ set: 0, error: nil }, sync({ "ok" => true, "metrics" => { @agent.to_s => call_read(author: "w-b") } }))
    assert_equal({ set: 0, error: nil }, sync({ "ok" => true, "metrics" => { @agent.to_s => M } }), "no card named")
    assert_nil metrics(@agent)
  end

  def test_a_failed_read_or_a_refused_value_is_the_passs_error
    assert_equal({ set: 0, error: "transcripts: Errno::EACCES" },
                 sync({ "ok" => false, "error" => "transcripts: Errno::EACCES", "status" => 503 }))
    assert_equal({ set: 0, error: "launcher not reachable" }, sync(:down))
    r = sync({ "ok" => true, "metrics" => { @agent.to_s => call_read(M.merge("price" => 1)) } })
    assert_equal 0, r[:set]
    assert_match(/comment #{@agent}: metrics: unknown price/, r[:error])
    assert_nil metrics(@agent)
  end
end
