# frozen_string_literal: true

require "test_helper"
require_relative "../support/ci_checks_case"

# The PR watch: a PR of a live card that closes without merging is told once, with the reason.
class CiChecksPrWatchTest < Minitest::Test
  include CiChecksCase

  # Every PR assigned to a live card is watched on the notifier's watch pass — never only while somebody
  # has the card open — and a close without merging is told once on the card and to its owner, with the reason
  def test_a_closed_unmerged_pr_alarms_the_card_and_pings_the_owner_once
    @http.pulls = [PR]
    log = StringIO.new
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: log)
    n.watch # the watch pass asks for the PR's state: nobody opened the card
    assert_equal [["o/r", "pr:112"]], @conn[:gh_pr_states].select_map(%i[repo ref])
    @states.run
    n.watch
    n.deliver
    assert_empty @launcher.sent, "an open PR alarms nobody"
    @http.pulls = [PR.merge("state" => "closed", "merged_at" => nil)]
    @http.events = [{ "event" => "base_ref_deleted" }, { "event" => "closed", "actor" => { "login" => "robertziel" } }]
    @now += 60
    @states.run
    n.watch
    n.deliver
    assert_equal 1, @launcher.sent.size, log.string
    assert_match(/PR o\/r#112 \(pr\) closed without merging \(base deleted\) while card ##{@id} "ship" is in In progress/,
                 @launcher.sent.first[1])
    said = @kb.activity(@id).select { |a| a[:kind] == "comment" }.map { |a| a[:body] }
    assert_equal ["PR o/r#112 (pr) closed without merging (base deleted) — pinged shop."], said
    3.times do
      @now += 60
      @states.run
      n.watch
      n.deliver
    end
    assert_equal 1, @launcher.sent.size, "one ping per close"
    assert_match(/pr watch: card #{@id} PR closed without merging, owner pinged/, log.string)
  end

  # the watch pass keeps an open PR's checks row asked, so the poller reads it before the card's first handoff
  # asks (that handoff was answered "not read yet" and refused). A merged or closed PR's checks are no longer asked.
  def test_the_watch_keeps_an_open_prs_checks_asked_and_a_merged_ones_not
    @http.pulls = [PR]
    @port.closed_prs(@card)
    assert_equal 0, @conn[:gh_pr_checks].count, "the PR's state is not read yet: nothing to keep"
    @states.run
    @port.closed_prs(@card)
    assert_equal [["o/r", "pr:112", @now, nil]], @conn[:gh_pr_checks].select_map(%i[repo ref requested_at checked_at])

    @conn[:gh_pr_checks].update(requested_at: @now - 700, checked_at: @now - 700, error: "old")
    @port.closed_prs(@card)
    assert_equal [@now, nil, nil], @conn[:gh_pr_checks].select_map(%i[requested_at checked_at error]).first,
                 "fell out of the poll window with no fresh answer: asked afresh, as a gate's read does"
    @conn[:gh_pr_checks].update(requested_at: @now - 700, checked_at: @now - 10, error: nil)
    @port.closed_prs(@card)
    assert_equal [@now, @now - 10], @conn[:gh_pr_checks].select_map(%i[requested_at checked_at]).first,
                 "a fresh answer is kept"

    @conn[:gh_pr_checks].delete
    @http.pulls = [MERGED]
    @now += 1
    @states.run
    @port.closed_prs(@card)
    assert_equal 0, @conn[:gh_pr_checks].count, "a merged PR's checks are not asked"
  end

  # a repo no project lists in ci_required is not asked by the watch (the poller could only store Unconfigured on
  # every run); a repo that has it is
  def test_the_watch_does_not_ask_the_checks_of_a_repo_without_ci_required
    @http.pulls = [PR]
    @port.closed_prs(@card)
    @states.run
    board = @conn[:boards].where(project_slug: "o-r")
    kept = board.get(:ci_required)
    board.update(ci_required: nil)
    @port.closed_prs(@card)
    assert_equal 0, @conn[:gh_pr_checks].count, "no ci_required: nothing asked"
    board.update(ci_required: kept)
    @port.closed_prs(@card)
    assert_equal [["o/r", "pr:112"]], @conn[:gh_pr_checks].select_map(%i[repo ref])
  end

  # the watch never hides a github service that does not poll — a request it made that stays unanswered is said as
  # such after stale_after, not "not read yet" for good
  def test_the_watch_does_not_hide_a_github_service_that_is_not_polling
    @http.pulls = [PR]
    @port.closed_prs(@card)
    @states.run
    asked = @now
    @port.closed_prs(@card)
    10.times do
      @now += 30
      @states.run
      @port.closed_prs(@card)
    end
    assert_equal asked, @conn[:gh_pr_checks].get(:requested_at)
    e = assert_raises(CK::Unavailable) { @port.pr_checks(@card) }
    assert_match(/was requested 300s ago and the github service has not polled it/, e.message)
  end

  # the first handoff of a card is no longer the first to ask — a watch pass and a poll came before it
  def test_a_first_handoff_after_a_watch_pass_and_a_poll_is_not_refused_as_unread
    @http.pulls = [PR]
    @http.runs = [{ "id" => 1, "status" => "queued", "started_at" => finish_at(@now), "completed_at" => nil }]
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
    n.watch # asks the PR's state
    @states.run
    n.watch # the PR is open: its checks are asked
    @poller.run
    hand_off(CI_URL)
    assert_equal "CI queued since #{Time.at(@now).utc.strftime('%H:%M')} UTC · PR #112",
                 @kb.gate_hold(@kb.card(@id), @kb.board_of("o-r"))
  end

  # a failed read of the close's reason tells nothing yet and is said as the PR's error; the close is told once, with
  # its reason, when the next poll reads it — never an "unknown" pinned on the alarm by a transient failure
  def test_a_close_whose_reason_read_fails_is_said_as_an_error_then_told_once_with_the_reason
    log = StringIO.new
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: log)
    n.watch
    @http.pulls = [PR.merge("state" => "closed", "merged_at" => nil)]
    @http.events = :fail
    @states.run
    n.watch
    n.deliver
    assert_empty @launcher.sent
    assert_match(/pr watch: card #{@id}: pr PR #112 on o\/r: GitHub read failed: GitHub 500/, log.string)
    @http.events = [{ "event" => "head_ref_deleted" }, { "event" => "closed", "actor" => { "login" => "ann" } }]
    3.times do
      @now += 60
      @states.run
      n.watch
      n.deliver
    end
    assert_equal 1, @launcher.sent.size, log.string
    assert_match(/PR o\/r#112 \(pr\) closed without merging \(head deleted\)/, @launcher.sent.first[1])
    assert_equal 1, @kb.activity(@id).count { |a| a[:kind] == "comment" }
  end

  # a close GitHub gave no closed_at is never told under a made-up key: said as the PR's error on every pass
  def test_a_close_with_no_closed_at_is_said_never_told
    @kb.pr_watch_pass
    @http.pulls = [PR.merge("state" => "closed", "merged_at" => nil, "closed_at" => nil)]
    @states.run
    assert_equal [[@id, "unavailable: pr PR #112 on o/r: closed, GitHub gave o/r#112 no closed_at"]], @kb.pr_watch_pass
    assert_empty @kb.activity(@id).select { |a| a[:kind] == "comment" }
    assert_empty @kb.pings(@id)
  end

  # a row polled as closed before closed_at / reason existed (an upgrade) is not told until the poller re-reads it —
  # then once, with the reason: never "()" first and the real close again after
  def test_a_closed_row_polled_before_the_upgrade_is_told_once_after_its_re_read
    @conn[:gh_pr_states].insert(repo: "o/r", ref: "pr:112", number: 112, state: "closed", checked_at: @now,
                                requested_at: @now)
    assert_equal [], @kb.pr_watch_pass, "no reason read yet: nothing told"
    @http.pulls = [PR.merge("state" => "closed", "merged_at" => nil)]
    @http.events = [{ "event" => "closed", "actor" => { "login" => "ann" } }]
    @now += 60
    @states.run
    assert_equal [[@id, :closed]], @kb.pr_watch_pass
    @now += 60
    @states.run
    assert_equal [], @kb.pr_watch_pass
    said = @kb.activity(@id).select { |a| a[:kind] == "comment" }.map { |a| a[:body] }
    assert_equal ["PR o/r#112 (pr) closed without merging (by ann) — pinged shop."], said
  end

  def test_a_card_in_a_terminal_column_is_not_watched
    b = @kb.board_of("o-r")
    refute_empty b.terminal
    b.terminal.each do |col|
      @conn[:cards].where(id: @id).update(column: col)
      assert_equal [], @kb.pr_watch_pass
    end
    assert_empty @conn[:gh_pr_states].all
  end

  def test_the_pr_watch_reads_both_sides_of_an_enrolled_card_and_says_a_failed_read
    @conn[:cards].where(id: @id).update(metadata: nil) # the setup's `pr` PR is no enrolled card's
    enrol!
    assign!("local", "https://github.com/o/r_local/pull/112")
    assign!("public", "https://github.com/o/r/pull/43")
    @kb.pr_watch_pass
    assert_equal [["o/r", "pr:43"], ["o/r_local", "pr:112"]], @conn[:gh_pr_states].order(:repo).select_map(%i[repo ref])
    @http.pulls = [PR.merge("number" => 43, "state" => "closed", "merged_at" => nil)] # 112: 404 on o/r_local
    @states.run
    local_down = %r{\Aunavailable: local PR #112 on o/r_local: GitHub read failed: .*404}
    pass = @kb.pr_watch_pass
    assert_equal 2, pass.size
    assert_includes pass, [@id, :closed], "the closed public PR is told although the local read failed"
    assert_match local_down, pass.first[1], "one entry per assigned PR, in the card's order (local, public)"
    # the close is told already; the local PR's failed read is still said on the next pass — never hidden by it
    @now += 60
    @states.run
    pass = @kb.pr_watch_pass
    assert_equal 1, pass.size
    assert_match local_down, pass.first[1]
    @http.pulls = []
    @now += 60
    @states.run
    pass = @kb.pr_watch_pass
    assert_equal 2, pass.size, "both reads failed: both said"
    assert_match local_down, pass.first[1]
    assert_match(%r{\Aunavailable: public PR #43 on o/r: GitHub read failed}, pass.last[1])
  end

  def test_a_bad_assignment_is_said_by_the_pr_watch
    # metadata prs is written only by kanban_pr_assign: a bad entry can only come from a raw write
    @conn[:cards].where(id: @id).update(metadata: JSON.generate("prs" => [{ "url" => "https://example.com/x",
"role" => "pr", }]))
    assert_match(/\Aunavailable: card ##{@id} metadata prs has an entry that is no PR URL/,
                 @kb.pr_watch_pass.first[1])
  end

  # a gate card whose PR closed is told what happened — never the generic "no PR whose checks could be read" — and its
  # owner is pinged by the PR watch
  def test_gate_card_whose_pr_closed_is_told_not_silent
    enrol!
    v3 = GreenCi.fixture("local_v4")
    a_second_earlier { @kb.board_save("o-r", v3, by: "operator") }
    assign!("local", "https://github.com/o/r_local/pull/112")
    assign!("public", "https://github.com/o/r/pull/43")
    @conn[:cards].where(id: @id).update(column: "public_human_review")
    @http.pulls = [MERGED, PR.merge("number" => 43, "state" => "closed", "merged_at" => nil)]
    @http.events = [{ "event" => "base_ref_deleted" }, { "event" => "closed", "actor" => { "login" => "robertziel" } }]
    log = StringIO.new
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: log)
    2.times do # the local PR's merge is read first, then the public PR's checks are asked
      n.watch
      @poller.run
      @states.run
    end
    n.watch
    n.deliver
    hold = "the PR o/r#43 closed without merging (base deleted)"
    assert_equal hold, @kb.card(@id)[:gate_hold]
    e = assert_raises(AgentsKanban::Invalid) { @kb.approve(@id, by: "operator") }
    assert_match(/card ##{@id} — #{Regexp.escape(hold)}/, e.message)
    assert_equal 1, @launcher.sent.size, log.string
    assert_match(/PR o\/r#43 \(public\) closed without merging \(base deleted\)/, @launcher.sent.first[1])
  end
end
