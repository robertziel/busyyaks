# frozen_string_literal: true

require "test_helper"
require_relative "../support/ci_checks_case"

# End to end on the Store: a handoff and an Approve wait for green CI, and a gated card's reads are kept fresh.
class CiChecksHandoffTest < Minitest::Test
  include CiChecksCase

  # the github service's last poll of a request lands seconds before the request leaves the window; the
  # handoff right after it uses that green read at once (first try) — never drops it and refuses "CI not read yet"
  def test_a_fresh_green_read_is_used_although_its_request_left_the_window
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    asked = @now
    e = assert_raises(AgentsKanban::Invalid) { hand_off(CI_URL) }
    assert_match(/CI not read yet/, e.message, "nothing read yet: refused")
    @now = asked + 595
    @poller.run # the last poll inside the window (requested_at >= now - 600)
    @now = asked + 608 # 608 s after the request, 13 s after the read
    hand_off(CI_URL)
    assert_equal [@kb.board_of("o-r").approvals.first.from, CI_URL], @kb.card(@id).values_at(:column, :ci_url)
    assert_equal [@now, asked + 595, "success"],
                 @conn[:gh_pr_checks].where(ref: "pr:112").get(%i[requested_at checked_at state]),
                 "the read is kept and the request renewed"
  end

  # a green read for an older head is still refused at the handoff (its ci_url names the new head's build),
  # and the request stays registered, so the service reads the new head
  def test_a_fresh_green_for_another_head_is_refused_and_asked_again
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    asked = @now
    @port.pr_checks(@card)
    @now = asked + 595
    @poller.run
    @now = asked + 608
    e = assert_raises(AgentsKanban::Invalid) { hand_off("https://ci.example.com/job/r/2/") }
    assert_match(%r{ci_url https://ci.example.com/job/r/2/ is not the build of abc}, e.message)
    assert_equal ["doing", nil], @kb.card(@id).values_at(:column, :handoff_at)
    assert_equal @now, @conn[:gh_pr_checks].where(ref: "pr:112").get(:requested_at), "asked again"
  end

  # past the window an answer older than stale_after (or a failed read) is not used: refused "CI not read
  # yet" and asked afresh (requested now, the old read dropped); the next poll answers and the retry passes
  def test_a_stale_read_past_the_window_is_refused_and_asked_again
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    asked = @now
    @port.pr_checks(@card)
    @poller.run
    @now = asked + 601 # read 601 s ago > stale_after 180
    e = assert_raises(AgentsKanban::Invalid) { hand_off(CI_URL) }
    assert_match(/CI not read yet \(asked now/, e.message)
    assert_equal [@now, nil], @conn[:gh_pr_checks].where(ref: "pr:112").get(%i[requested_at checked_at])
    @conn[:gh_pr_checks].where(ref: "pr:112").update(requested_at: asked, checked_at: @now - 5, error: "boom")
    assert_equal "unpolled", @port.pr_checks(@card)[:state], "a failed read past the window is asked afresh too"
    assert_equal [@now, nil, nil], @conn[:gh_pr_checks].where(ref: "pr:112").get(%i[requested_at checked_at error])
    @poller.run
    hand_off(CI_URL)
    assert_equal CI_URL, @kb.card(@id)[:ci_url]
  end

  # a request the service has not answered yet is refused, inside the window too
  def test_an_unread_request_is_refused
    @port.pr_checks(@card)
    @now += 30
    e = assert_raises(AgentsKanban::Invalid) { hand_off(CI_URL) }
    assert_match(/CI not read yet/, e.message)
    assert_equal "doing", @kb.card(@id)[:column]
  end

  # end to end on a local (v3) board: the Store refuses the final approval (Public: Human review → Awaiting merge)
  # while the local PR is open, then while the card records no public PR, then on the public PR's CI; a failed or stale
  # read is refused as unknown, never guessed.
  def test_the_store_gates_the_public_step_on_the_local_merge_and_the_public_ci
    enrol!
    v3 = GreenCi.fixture("local_v4")
    @kb.board_save("o-r", v3, by: "operator")
    assign!("local", "https://github.com/o/r_local/pull/112")
    @conn[:cards].where(id: @id).update(column: "public_human_review")
    unread = "the local PR o/r_local#112 is not read yet (asked now — try again in a minute)" # an approval or a handoff
    drag_way = "A drag into Awaiting merge approves without asking CI"
    approve_refused(/Public: Human review → Awaiting merge\): card ##{@id} — #{Regexp.escape("#{unread}. #{drag_way}")}\z/)
    @http.pulls = [PR]
    @poller.run
    approve_refused(/the local PR o\/r_local#112 is still open/, drag: true)
    @http.pulls = [PUB, PR.merge("state" => "closed", "merged_at" => "2026-11-09T10:00:00Z")]
    @http.statuses = [{ "state" => "pending", "updated_at" => finish_at(@now) }]
    @poller.run
    none = "card ##{@id} has no public PR assigned (kanban_pr_assign role public)"
    approve_refused(/CI state of card ##{@id} is unknown — #{Regexp.escape("#{none}. #{drag_way}")}\z/)
    assign!("public", "https://github.com/o/r/pull/5")
    approve_refused(/its PR of card ##{@id} — CI not read yet/)
    # the watch pass and the waiting counts hand the port RAW rows (metadata = its JSON text)
    _, state, = @kb.approval_prefetch_pass.find { |id, *| id == @id }
    assert_equal "unpolled", state, "the raw row's prs.public is read, not \"no public PR assigned\""
    @poller.run
    approve_refused(/PR #5 of card ##{@id} — CI is still running/, drag: true)
    @http.define_singleton_method(:get) { |*| [401, {}, '{"message":"Bad credentials"}'] }
    @poller.run
    approve_refused(/CI state of card ##{@id} is unknown — GitHub check poll .* failed/)
  end

  # drag: the step's own transition (a plain drag is never refused)
  def approve_refused(pattern, drag: false)
    e = assert_raises(AgentsKanban::Invalid) do
      # the step's named transition asks CI like the button; a plain drag never does
      drag ? @kb.move(@id, transition: "Approve", by: "operator") : @kb.approve(@id, by: "operator")
    end
    assert_match(pattern, e.message)
    assert_equal ["public_human_review", nil], @kb.card(@id).values_at(:column, :approved_at)
  end

  # end to end (card #247, the operator: "Mirror: Human review should be after CI passes, not before!"): busyyaks's
  # Store is built with the port and the board's gates require green CI, so the HANDOFF into the gate is
  # refused until the github service read the PR's checks green — and the operator's Approve right after it answers at
  # once.
  def test_the_handoff_waits_for_green_ci_and_approve_then_answers_at_once
    hand = -> { @kb.handoff(@id, qa: "open the board and check the card moves", pr_url: "https://github.com/o/r/pull/112",
                                 ci_url: "https://ci.example.com/job/r/1/", ui_change: false, by: "lead") }
    refused = lambda do |said|
      e = assert_raises(AgentsKanban::Invalid) { hand.call }
      assert_match(/\Anot handed off \(→ .+\): #{said}; hand off once CI is green\z/, e.message)
      assert_equal ["doing", nil], @kb.card(@id).values_at(:column, :handoff_at)
    end
    refused.call(/its PR of card ##{@id} — CI not read yet \(asked now — hand off again in a minute\)/)
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "pending", "updated_at" => finish_at(@now) }]
    @poller.run
    refused.call(/PR #112 of card ##{@id} — CI is still running/)
    @http.statuses = [{ "state" => "failure", "updated_at" => finish_at(@now) }]
    @poller.run
    refused.call(/PR #112 of card ##{@id} — CI failed/)
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @poller.run
    hand.call
    step = @kb.board_of("o-r").approvals.first
    assert_equal step.from, @kb.card(@id)[:column]
    @kb.approve(@id, by: "operator")
    assert_equal [step.to, "operator"], @kb.card(@id).values_at(:column, :approved_by)
  end

  # the notifier's watch pass keeps every gated card's approval checks asked (the engine's approval
  # prefetch), so the github service always holds a fresh answer — a card handed off 30 min ago, far past the poll
  # window, is approved on the FIRST click; red or pending is still refused with its state; a card that left the gate
  # drops out of the poll.
  def test_a_card_handed_off_30_min_ago_is_approved_on_the_first_click
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    handoff!
    assert_equal [%w[o/r pr:112]], @conn[:gh_pr_checks].select_map(%i[repo ref]), "the handoff asked"
    run_services_for(1800)
    step = @kb.board_of("o-r").approvals.first
    @kb.approve(@id, by: "operator")
    assert_equal [step.to, "operator"], @kb.card(@id).values_at(:column, :approved_by)
  end

  # CI re-run on the gated card (a new push, a rebuild) goes pending or red: the Approve says so on the first click
  def test_a_gated_card_s_red_or_pending_ci_is_refused_with_its_state_on_the_first_click
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    handoff!
    { "pending" => /PR #112 .* CI is still running/, "failure" => /PR #112 .* CI failed/ }.each do |state, pattern|
      @http.statuses = [{ "state" => state, "updated_at" => finish_at(@now) }]
      run_services_for(1800)
      assert_match(pattern, assert_raises(AgentsKanban::Invalid) { @kb.approve(@id, by: "operator") }.message)
    end
  end

  def test_a_card_that_left_the_gate_is_no_longer_polled
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    handoff!
    run_services_for(120)
    @kb.move(@id, column: "backlog", by: "operator") # parked: neither a gate nor the idle watch's working column
    run_services_for(1800)
    asked = @conn[:gh_pr_checks].where(repo: "o/r", ref: "pr:112").get(:requested_at)
    assert_operator @now - asked, :>, 600, "nobody asks for it any more"
    assert_equal 0, @poller.run, "outside the poll window: the github service stops polling it"
  end

  # a gated card is polled every minute for as long as it waits: an unchanged PR and checks cost no rate limit (304)
  def test_an_unchanged_gated_pr_costs_no_rate_limit
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    handoff!
    run_services_for(120)
    paid = @client.calls
    free = @client.not_modified
    assert_equal 3, paid, "pulls/N + status + check-runs, once"
    run_services_for(1800)
    assert_equal paid, @client.calls, "30 polls later: every read a 304"
    assert_equal free + (30 * 3), @client.not_modified
    @http.statuses = [{ "state" => "failure", "updated_at" => finish_at(@now) }]
    run_services_for(60)
    assert_equal paid + 1, @client.calls, "the changed status is read (the rest still 304)"
    assert_match(/CI failed/, assert_raises(AgentsKanban::Invalid) { @kb.approve(@id, by: "operator") }.message)
  end

  # the poller's ETag cache keeps only the fields it reads, and forgets a URL nobody read for the poll window
  def test_the_etag_cache_is_slim_and_pruned
    @http.pulls = [PR.merge("body" => "x" * 10_000, "head" => { "sha" => "abc", "repo" => { "big" => "y" * 10_000 } })]
    at = finish_at(@now)
    @http.statuses = [{ "state" => "success", "updated_at" => at, "description" => "z" * 10_000 }]
    handoff!
    run_services_for(120)
    pages = -> { @conn[:gh_pages].where(Sequel.like(:url, "ci:%")).order(:url).select_map(%i[url items]) }
    urls = ["/repos/o/r/commits/abc/check-runs?per_page=100&page=1",
            "/repos/o/r/commits/abc/status?per_page=100&page=1", "/repos/o/r/pulls/112",]
    assert_equal urls.map { |u| CK::Poller.cache_key(u) }.sort, pages.call.map(&:first)
    # every page = exactly the fields the poller reads: no PR body, no repo, no status description
    assert_equal [{ "check_runs" => [], "total_count" => 0 },
                  { "statuses" => [{ "state" => "success", "updated_at" => at, "context" => "jenkins/ci",
                                     "created_at" => at, "target_url" => CI_URL, }], "total_count" => 1, },
                  { "number" => 112, "state" => "open", "head" => { "sha" => "abc" }, "base" => { "ref" => "local" },
                    "draft" => false, "mergeable" => true, "mergeable_state" => "clean", },],
                 pages.call.map { |_, i| JSON.parse(i) }
    run_services_for(1800)
    assert_equal 3, pages.call.size, "read every minute (304): kept"
    @kb.move(@id, column: "backlog", by: "operator")
    run_services_for(1260) # the last request lapses after 600 s, its pages 600 s after their last read
    assert_empty pages.call, "nobody read them for the poll window: deleted"
  end

  def waiting_now = @kb.waiting_cards(["o-r"])
  def held_now = waiting_now.held.fetch("o-r", []).map { |c| c[:gate_hold] }
  def pings_now = @conn[:card_pings].where(card_id: @id, reason: "gate_red").count
  def gate_log = @conn[:card_activity].where(card_id: @id, kind: "gate").order(:id).select_map(:body)

  def test_the_local_human_review_gate_counts_only_while_approvable_now
    local_gate!
    run_services_for(120)
    assert_equal [@id], waiting_now.by_slug.fetch("o-r").map { |c| c[:id] }, "green: waiting for you"
    assert_empty held_now
    @http.statuses = [{ "state" => "failure", "updated_at" => finish_at(@now) }]
    run_services_for(120)
    assert_equal ["PR #112: CI failed"], held_now
    assert_nil waiting_now.by_slug["o-r"], "red: not waiting for you"
    assert_equal 1, pings_now, "the owner is pinged to fix it, once"
    run_services_for(300)
    assert_equal 1, pings_now
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    run_services_for(120)
    assert_empty held_now
    assert_equal ["waiting for CI: PR #112: CI failed — pinged shop",
                  "ready for your approval: Local: Human review, CI green (was: PR #112: CI failed)",], gate_log
    @kb.approve(@id, by: "operator")
    assert_equal "local_merged_pr", @kb.card(@id)[:column]
  end

  # new commits pushed after the handoff: the reviewer has not seen them — held, and Approve refused, even on green
  def test_new_commits_since_the_handoff_hold_the_card_and_refuse_the_approval
    local_gate!
    @http.pulls = [PR.merge("head" => { "sha" => "def" })]
    @http.statuses = [{ "state" => "pending", "updated_at" => finish_at(@now) }]
    run_services_for(120)
    assert_equal ["PR #112: CI is still running"], held_now
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    run_services_for(120)
    moved = "new commits since the handoff (abc → def): the reviewer has not seen them"
    assert_equal [moved], held_now
    e = assert_raises(AgentsKanban::Invalid) { @kb.approve(@id, by: "operator") }
    assert_equal "not approved (Local: Human review → Local: Merged): card ##{@id} — #{moved}; hand it back for review. " \
                 "A drag into Local: Merged approves without asking CI", e.message
    assert_equal "local_human_review", @kb.card(@id)[:column]
  end
end
