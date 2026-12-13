# frozen_string_literal: true

require "test_helper"
require_relative "../support/ci_checks_case"

# A card that waited in an approval gate longer than the poll window is approved on the first click.
class CiChecksGateGuardTest < Minitest::Test
  include CiChecksCase

  def test_each_approval_gate_s_first_approve_succeeds_after_waiting_longer_than_the_poll_window
    gates = gated_cards
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
    wait_in_the_gates(n, 2 * 600) # twice wanted_for
    assert_empty CK.stale_gates(@kb, @port), "the guard: every gated card's reads are inside the window"
    gates.each do |gate, id|
      @kb.approve(id, by: "operator") # "not read yet (asked now — try again in a minute)"
      assert @kb.card(id)[:approved_at], "#{gate}: approved on the first click"
    end
  end

  # the live guard: a card the operator can Approve whose reads fell out of the poll window is listed with each read
  # (never asked, or how long ago) and said by the notifier once per change, and once when fresh again
  def test_the_gate_guard_names_a_gated_card_whose_reads_left_the_window
    gates = gated_cards
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
    final = gates.fetch("awaiting_merge")
    never = CK.stale_gates(@kb, @port).find { |g| g[:card] == final }
    assert_equal({ card: final, project: "o-r", column: "awaiting_merge",
                   reads: [{ repo: "o/r_local", ref: "pr:115", age: nil }], }, never, "never asked")
    wait_in_the_gates(n, 120)
    assert_empty CK.stale_gates(@kb, @port)
    @now += 601 # no watch pass for longer than the window (the prefetch skipped them)
    stale = CK.stale_gates(@kb, @port).to_h { |g| [g[:card], g[:reads]] }
    assert_equal gates.values.sort, stale.keys.sort
    assert_equal [{ repo: "o/r_local", ref: "pr:115", age: 601 }, { repo: "o/r", ref: "pr:6", age: 601 }], stale[final]
    assert_equal [{ repo: "o/r_local", ref: "pr:113", age: 601 }, { repo: "o/r_local", ref: "merge:113", age: 601 }],
                 stale[gates.fetch("deploy_check")]
    assert_equal 0, @conn[:gh_pr_checks].where(Sequel.lit("requested_at > ?", @now - 601)).count, "the guard asks nothing"

    log = StringIO.new
    guard = CK::GateGuard.new(log: log, window: 600)
    guard.check(CK.stale_gates(@kb, @port))
    @now += 30 # the ages grow every pass — not a change, nothing said again
    guard.check(CK.stale_gates(@kb, @port))
    n.watch
    guard.check(CK.stale_gates(@kb, @port))
    lines = log.string.lines.map(&:chomp)
    assert_equal 8, lines.size, log.string
    assert_includes lines, "gate guard: card #{final} (awaiting_merge): o/r_local pr:115 last asked 601s ago; o/r pr:6 " \
                           "last asked 601s ago — not answered inside the 600s poll window: its Approve is refused " \
                           "until each is read"
    assert_includes lines, "gate guard: card #{final} reads fresh again"
  end

  # a row the github service failed to read refuses the Approve (Unavailable) — the guard names it
  # with the poll's error, said again only when the error changes
  def test_the_gate_guard_names_a_failed_poll
    gates = gated_cards
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
    wait_in_the_gates(n, 60)
    first = gates.fetch("local_human_review")
    @conn[:gh_pr_checks].where(repo: "o/r_local", ref: "pr:112").update(error: "403 rate limited")
    stale = CK.stale_gates(@kb, @port).to_h { |g| [g[:card], g[:reads]] }
    assert_equal({ first => [{ repo: "o/r_local", ref: "pr:112", age: 0, error: "403 rate limited" }] }, stale)
    log = StringIO.new
    guard = CK::GateGuard.new(log: log, window: 600)
    guard.check(CK.stale_gates(@kb, @port))
    @now += 30
    guard.check(CK.stale_gates(@kb, @port))
    @conn[:gh_pr_checks].where(repo: "o/r_local", ref: "pr:112").update(error: "502 bad gateway")
    guard.check(CK.stale_gates(@kb, @port))
    assert_equal ["gate guard: card #{first} (local_human_review): o/r_local pr:112 poll failed: 403 rate limited — " \
                  "not answered inside the 600s poll window: its Approve is refused until each is read",
                  "gate guard: card #{first} (local_human_review): o/r_local pr:112 poll failed: 502 bad gateway — " \
                  "not answered inside the 600s poll window: its Approve is refused until each is read",],
                 log.string.lines.map(&:chomp)
  end

  # a stored answer judged by the repo's former checks is no answer — the guard names it, and the Approve list
  # never shows the old verdict; judged again, it is fresh
  def test_the_gate_guard_names_an_answer_judged_before_the_required_checks_changed
    gates = gated_cards
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
    wait_in_the_gates(n, 60)
    first = gates.fetch("local_human_review")
    assert_empty CK.stale_gates(@kb, @port)
    @now += 1
    @conn[:boards].where(project_slug: "o-r").update(updated_at: @now) # the list was saved after those answers
    stale = CK.stale_gates(@kb, @port).to_h { |g| [g[:card], g[:reads]] }
    assert_equal [{ repo: "o/r_local", ref: "pr:112", age: 1, why: "the repo's required checks changed" }], stale[first]
    @conn[:gh_pr_checks].update(checked_at: @now + 1, requested_at: @now + 1)
    @now += 1
    assert_empty CK.stale_gates(@kb, @port), "judged by the new list: an answer again"
  end

  # inside the window, a row the github service stopped answering refuses the Approve
  # (Unavailable) — the guard names it: requested and never polled, or an answer older than stale_after
  def test_the_gate_guard_names_a_stalled_github_service
    gates = gated_cards
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
    wait_in_the_gates(n, 60)
    first = gates.fetch("local_human_review")
    # the board was saved long before the answers this test ages: an answer older than its repo's list is read again
    #, which is not the stall under test
    @conn[:boards].where(project_slug: "o-r").update(updated_at: @now - 1000)
    @conn[:gh_pr_checks].where(repo: "o/r_local", ref: "pr:112").update(checked_at: @now - 181)
    assert_raises(CK::Unavailable) { @port.approval_checks(@kb.card(first), CK.steps(@kb.board_of("o-r")).first) }
    @conn[:gh_pr_checks].where(repo: "o/r_local", ref: "pr:112").update(checked_at: @now - 181, requested_at: @now)
    stale = CK.stale_gates(@kb, @port).to_h { |g| [g[:card], g[:reads]] }
    assert_equal({ first => [{ repo: "o/r_local", ref: "pr:112", age: 0,
                               why: "answer older than 180s (github service stopped?)", }] }, stale)
    @conn[:gh_pr_checks].where(repo: "o/r_local", ref: "pr:112").update(checked_at: nil, requested_at: @now - 181)
    assert_equal [{ repo: "o/r_local", ref: "pr:112", age: 181,
                    why: "requested, not polled within 180s (github service running?)", }],
                 CK.stale_gates(@kb, @port).to_h { |g| [g[:card], g[:reads]] }[first]
    log = StringIO.new
    CK::GateGuard.new(log: log, window: 600).check(CK.stale_gates(@kb, @port))
    assert_match(/card #{first} \(local_human_review\): o\/r_local pr:112 requested, not polled within 180s/, log.string)
  end
end
