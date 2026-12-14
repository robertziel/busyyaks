# frozen_string_literal: true

require "test_helper"
require_relative "../support/ci_checks_case"

# The progress watch's evidence on the real Port + Poller, and the notifier's escalation on it.
class CiChecksProgressTest < Minitest::Test
  include CiChecksCase

  # the progress watch's evidence — the followed PR's head + that head's CI (a rebuild of the same head is a
  # new key), each branch the card names that the scanner saw; a project never scanned, a stale poll → Unavailable
  def test_progress_reads_the_pr_head_its_ci_and_the_named_branches
    @conn[:projects].where(slug: "o-r").update(branch_tips: JSON.generate("card/1-x" => %w[c1c1c1c1c1], "main" => %w[m1]),
                                               remote_heads: "[]")
    assert_equal [], @port.progress(@kb.card(@id)), "not polled yet, no branch named: nothing"
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "pending", "updated_at" => finish_at(@now - 50) }]
    @poller.run
    @kb.comment(@id, body: "pushed to card/1-x.", author: "lead")
    got = @port.progress(@kb.card(@id))
    assert_equal [["pr head", "abc", "PR o/r#112 head abc"], ["ci", "abc pending #{CI_URL}", "CI pending on abc"],
                  ["branch card/1-x", "c1c1c1c1c1", "branch card/1-x at c1c1c1c"],],
                 got.map { |e| e.values_at(:kind, :key, :text) }
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now - 20) }]
    @poller.run
    ci = @port.progress(@kb.card(@id)).find { |e| e[:kind] == "ci" }
    assert_equal "abc success #{@now - 20} #{CI_URL}", ci[:key], "a finished check is a new key"
    assert_equal ["pr head", "ci", "branch card/1-x", "branch main"],
                 (@kb.update(@id, { "title" => "ship main" }, by: "lead") && @port.progress(@kb.card(@id))).map { |e| e[:kind] }
    assert_a_base_branch_is_never_progress
    @conn[:projects].where(slug: "o-r").update(remote_heads: nil)
    assert_progress_unavailable("o-r has not been read by the scanner yet")
    @conn[:projects].where(slug: "o-r").update(remote_heads: "[]")
    @conn[:projects].where(slug: "o-r").update(default_ref: "card/1-x", public_base: "main")
    assert_equal ["pr head", "ci"], @port.progress(@kb.card(@id)).map { |e| e[:kind] }
    assert_equal ["the card's PR head", "the CI on that head", "commits on the branches the card names"], @port.progress_kinds
    @conn[:projects].where(slug: "o-r").update(branch_tips: nil)
    assert_progress_unavailable("o-r has not been read by the scanner yet")
    @now += 200 # past stale_after (180), inside the poll window (600)
    @conn[:projects].where(slug: "o-r").update(branch_tips: "{}", remote_heads: "[]")
    assert_progress_unavailable("GitHub check status for o/r pr:112 is 200s old (github service stopped?)")
  end

  # a queued CI reaches the engine as pending; the progress watch still says (and keys) it queued, so the move to
  # running is a change
  def test_progress_says_a_queued_ci_queued_and_its_start_is_a_new_key
    @conn[:projects].where(slug: "o-r").update(branch_tips: "{}", remote_heads: "[]")
    @http.pulls = [PR]
    @http.runs = [{ "id" => 1, "status" => "queued", "started_at" => finish_at(@now - 50), "completed_at" => nil }]
    @port.progress(@kb.card(@id))
    @poller.run
    queued = @port.progress(@kb.card(@id)).find { |e| e[:kind] == "ci" }
    assert_equal ["abc queued #{CI_URL}", "CI queued on abc"], queued.values_at(:key, :text)
    @http.runs = [{ "id" => 1, "status" => "in_progress", "started_at" => finish_at(@now - 50), "completed_at" => nil }]
    @poller.run
    running = @port.progress(@kb.card(@id)).find { |e| e[:kind] == "ci" }
    assert_equal ["abc pending #{CI_URL}", "CI pending on abc"], running.values_at(:key, :text)
  end

  def assert_a_base_branch_is_never_progress
    # a base branch (the checkout's, a remote's default branch) moves with every other card's merge: never
    # this card's progress
    @conn[:projects].where(slug: "o-r").update(default_ref: "main")
    assert_equal ["pr head", "ci", "branch card/1-x"], @port.progress(@kb.card(@id)).map { |e| e[:kind] }
    # a plain (not enrolled) repo whose checkout sits on another branch: its remote's default branch (origin/HEAD →
    # main) still never counts
    @conn[:projects].where(slug: "o-r").update(default_ref: "card/2-y", remote_heads: JSON.generate(["main"]))
    assert_equal ["pr head", "ci", "branch card/1-x"], @port.progress(@kb.card(@id)).map { |e| e[:kind] }
  end

  def assert_progress_unavailable(message)
    e = assert_raises(CK::Unavailable) { @port.progress(@kb.card(@id)) }
    assert_equal message, e.message
  end

  # a card with several PRs follows each one — the kinds name the PR, so one PR's push is never read
  # as another's
  def test_progress_follows_every_assigned_pr
    @conn[:projects].where(slug: "o-r").update(branch_tips: "{}", remote_heads: "[]")
    assign!("pr", "https://github.com/o/r/pull/7")
    @http.pulls = [PR, PR.merge("number" => 7, "head" => { "sha" => "def" })]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now - 50) }]
    @port.progress(@kb.card(@id))
    @poller.run
    got = @port.progress(@kb.card(@id))
    assert_equal [["pr head o/r#112", "abc", "PR o/r#112 head abc"], ["ci o/r#112", "CI success on abc (o/r#112)"],
                  ["pr head o/r#7", "def", "PR o/r#7 head def"], ["ci o/r#7", "CI success on def (o/r#7)"],],
                 got.map { |e| e[:kind].start_with?("ci") ? e.values_at(:kind, :text) : e.values_at(:kind, :key, :text) }
  end

  # the wiring: the notifier's watch pass runs the engine's progress watch on this Port — a quiet card pings its owner
  # naming the PR head, then gets the busyyaks comment, then counts as waiting
  def test_the_notifier_escalates_a_quiet_card_with_the_ports_evidence
    @conn[:projects].where(slug: "o-r").update(branch_tips: "{}", remote_heads: "[]")
    @http.pulls = [PR]
    @port.progress(@kb.card(@id))
    @poller.run
    @kb.progress_watch_pass # the head first seen now
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
    # the notifier's cadence: a watch pass a minute (the poller answers each pass's requests)
    step = lambda do |mins|
      mins.times do
        @now += 60
        @poller.run
        n.deliver
        n.watch
      end
    end
    step.call(30)
    ping = @conn[:card_pings].where(card_id: @id, reason: "progress").first
    assert_includes ping[:text], "PR o/r#112 head abc since"
    step.call(30)
    assert_equal 1, @conn[:card_activity].where(card_id: @id, author: "busyyaks", kind: "comment")
                                         .where(Sequel.like(:body, "**No progress**%")).count
    step.call(30)
    assert_equal 1, @kb.waiting_counts(["o-r"]).waiting["o-r"]
    assert_match(/\Ano progress for 90 min/, @kb.card(@id)[:progress_stale])
  end
end
