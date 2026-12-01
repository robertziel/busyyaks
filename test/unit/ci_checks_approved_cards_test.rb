# frozen_string_literal: true

require "test_helper"
require_relative "../support/ci_checks_case"

# The quiet-card ping on an approved card, and a mergeable answer that is not known yet.
class CiChecksApprovedCardsTest < Minitest::Test
  include CiChecksCase

  def assert_held(text, nxt)
    refute_includes text, "take its next step"
    assert_includes text, "It is approved but held:"
    assert_match(/CI failed|merge is failure/, text) # an open PR's head, or the merge commit once merged
    assert_includes text, "Its next step (#{nxt}) waits for green checks"
  end

  APPROVED.each do |gate, (column, nxt)|
    define_method(:"test_approved_in_#{column}_green_ci_says_take_the_next_step") do
      text = quiet_ping(approved_card(gate))
      assert_includes text, "It is approved: take its next step (#{nxt})"
      refute_includes text, "held"
      refute_includes text, "not read"
    end

    define_method(:"test_approved_in_#{column}_red_ci_names_the_hold") do
      id = approved_card(gate)
      red!
      assert_held(quiet_ping(id), nxt)
    end
  end

  def test_approved_in_local_merged_with_a_merged_pr_green_merge_commit_says_take_the_next_step
    id = approved_card("local_human_review")
    merge_the_local_pr!
    assert_includes quiet_ping(id), "It is approved: take its next step (Local: Deploy check)"
  end

  def test_approved_in_local_merged_with_a_merged_pr_red_merge_commit_names_the_hold
    id = approved_card("local_human_review")
    merge_the_local_pr!
    red!
    assert_held(quiet_ping(id), "Local: Deploy check")
  end

  def test_an_approved_cards_rows_stay_inside_the_poll_window_in_every_column
    ids = APPROVED.keys.map { |gate| approved_card_keeping_the_lead(gate) }
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
    wait_with_the_scanner(n, 2 * 600)
    ids.each do |id|
      c = @kb.card(id)
      step = CK.steps(@kb.board_of("o-r")).find { |s| s[:to] == c[:column] }
      assert_empty @port.stale_reads(c, step), "#{c[:column]}: every row its approving step reads is still polled"
      assert_equal "success", @port.approval_checks(c, step)[:state], c[:column]
    end
  end

  # An open PR's mergeable answer that is not known yet: nothing is known, so it is unread for the ping, and it still
  # refuses an Approve and a handoff. nil = a row read before the merge fields existed (written after each poll).
  UNREAD_MERGE = { "fields" => nil, "computing" => { "mergeable" => nil, "mergeable_state" => "unknown" },
                   "base_commit" => { "mergeable" => false, "mergeable_state" => "dirty" }, }.freeze
  # the column that reads an open PR's mergeable answer → [approval gate, repo, its PR]
  OPEN_PR = { "local_merged_pr" => ["local_human_review", "o/r_local", 112],
              "awaiting_merge" => ["public_human_review", "o/r", 5], }.freeze

  def make_unread(shape, number) = UNREAD_MERGE.fetch(shape)&.then do |fields|
    @http.pulls = @http.pulls.map { |p| p["number"] == number ? p.merge(fields) : p }
  end

  def unread_row(shape, repo, number)
    return nil unless shape == "fields"

    -> { @conn[:gh_pr_checks].where(repo: repo, ref: "pr:#{number}").update(base: nil, draft: nil, merge_state: nil) }
  end

  UNREAD_MERGE.each_key do |shape|
    OPEN_PR.each do |column, (gate, repo, number)|
      define_method(:"test_#{column}_#{shape}_unread_is_not_a_hold") do
        id = approved_card(gate)
        make_unread(shape, number)
        text = quiet_ping(id, &unread_row(shape, repo, number))
        assert_match(/It is approved; .*(not read yet|still computing).*\(asked now/, text)
        assert_includes text, "Read its checks before its next step"
        refute_includes text, "held"
        refute_includes text, "take its next step"
      end

      # computing is the one shape the operator's Approve goes through (test_*_computing_is_approved)
      next if shape == "computing"

      define_method(:"test_#{gate}_#{shape}_unread_still_refuses_the_approve") do
        id = gated_cards.fetch(gate)
        hand_in(id) if gate == "local_human_review"
        step = CK.steps(@kb.board_of("o-r")).find { |s| s[:from] == gate }
        make_unread(shape, number)
        # twice: the final step reads the public PR only once its local PR reads merged
        2.times do
          @port.approval_checks(@kb.card(id), step)
          @poller.run
        end
        unread_row(shape, repo, number)&.call
        answer = @port.approval_checks(@kb.card(id), step)
        assert_equal "unpolled", answer[:state]
        assert_match(/not read yet|still computing/, answer[:reason], "the mergeable answer, not an unread CI row")
        e = assert_raises(AgentsKanban::Invalid) { @kb.approve(id, by: "operator") }
        assert_match(/not approved .*(not read yet|still computing)/, e.message)
        assert_equal gate, @kb.card(id)[:column]
        assert_nil @kb.card(id)[:approved_at]
        n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
        n.watch # a gate card's hold is read off the watch pass's last view
        assert_match(/not read yet|still computing/, @kb.gate_hold(@kb.card(id), @kb.board_of("o-r")), "held, not approvable")
        assert_equal 0, @conn[:card_pings].where(card_id: id, reason: "gate_red").count, "unread is never called red"
      end
    end

    define_method(:"test_#{shape}_unread_still_refuses_the_handoff") do
      id = gated_cards.fetch("local_human_review")
      @conn[:cards].where(id: id).update(column: "local_agent_review")
      step = CK.steps(@kb.board_of("o-r")).first
      make_unread(shape, 112)
      @port.approval_checks(@kb.card(id), step)
      @poller.run
      unread_row(shape, "o/r_local", 112)&.call
      e = assert_raises(AgentsKanban::Invalid) do
        @kb.handoff(id, qa: "Open the page and check the row", pr_url: "https://github.com/o/r_local/pull/112",
                        ci_url: CI_URL, ui_change: false, by: "lead")
      end
      assert_match(/not handed off .*(not read yet|still computing)/, e.message)
      assert_equal "local_agent_review", @kb.card(id)[:column]
    end
  end

  # Every merge into the base makes GitHub compute each open PR's mergeability afresh, and the operator's Approve was
  # refused 422 ("GitHub is still computing whether the local PR merges cleanly") until a poll read it again. At the
  # Approve, computing refuses nothing: the card is approved, the gate holds nothing, it is not marked needs rebase;
  # the approved card's next step then waits for a known answer (test_*_computing_unread_*).
  OPEN_PR.each do |column, (gate, repo, number)|
    define_method(:"test_#{gate}_computing_is_approved") do
      id = gated_cards.fetch(gate)
      hand_in(id) if gate == "local_human_review"
      step = CK.steps(@kb.board_of("o-r")).find { |s| s[:from] == gate }
      make_unread("computing", number)
      2.times do
        @port.approval_checks(@kb.card(id), step)
        @poller.run
      end
      assert_equal "computing", @conn[:gh_pr_checks].where(repo: repo, ref: "pr:#{number}").get(:merge_state)
      n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
      n.watch
      assert_nil @kb.gate_hold(@kb.card(id), @kb.board_of("o-r")), "ready for approval, not held"
      @kb.approve(id, by: "operator")
      card = @kb.card(id)
      assert_equal column, card[:column]
      refute_nil card[:approved_at]
      assert_equal 0, @conn[:ci_watches].where(card_id: id, kind: "rebase").count, "not marked needs rebase"
    end

    # the computed answer turns out a conflict after the Approve — no needs-rebase mark (nothing was
    # known to rebase onto at the Approve), but the approved card's own reads see it: its step answers rebase: and its
    # owner's ping says it is held on the conflict, never "take its next step"
    define_method(:"test_#{gate}_a_conflict_computed_after_the_approve_holds_the_next_step") do
      id = gated_cards.fetch(gate)
      @conn[:projects].where(slug: "o-r").update(scanned_at: @now, branch_tips: "{}", remote_heads: "{}")
      @kb.register_session(session: "shop", project: "o-r", type: "plain", launcher: "fullclaude", by: "lead")
      @kb.set_owner(id, session: "shop", by: "lead")
      hand_in(id) if gate == "local_human_review"
      step = CK.steps(@kb.board_of("o-r")).find { |s| s[:from] == gate }
      make_unread("computing", number)
      2.times do
        @port.approval_checks(@kb.card(id), step)
        @poller.run
      end
      @kb.approve(id, by: "operator")
      @conn[:card_pings].delete
      base = gate == "local_human_review" ? "local" : "main"
      sha = "c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0"
      dirty = { "mergeable" => false, "mergeable_state" => "dirty", "base" => { "ref" => base, "sha" => sha } }
      @http.pulls = @http.pulls.map { |p| p["number"] == number ? p.merge(dirty) : p }
      text = quiet_ping(id)
      assert_equal({ state: "conflicts", base: base, base_sha: sha }, @port.approval_checks(@kb.card(id), step)[:rebase])
      assert_includes text, "It is approved but held: PR ##{number} conflicts with #{base}"
      refute_includes text, "take its next step"
    end
  end

  def test_a_row_truly_unread_says_unread_never_a_hold
    id = approved_card("public_human_review")
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
    wait_with_the_scanner(n, STRETCH - 60)
    @conn[:gh_pr_checks].delete # nothing read: as on a service that never answered this row
    @now += 90
    @conn[:projects].where(slug: "o-r").update(scanned_at: @now)
    n.watch
    text = @conn[:card_pings].where(card_id: id, session: "shop", reason: "progress").get(:text)
    assert_match(/It is approved; .*not read yet \(asked now/, text)
    refute_includes text, "held"
    refute_includes text, "take its next step"
  end

  # several cards on one board: one lead registration owns them all
  def approved_card_keeping_the_lead(gate)
    @cards ||= gated_cards
    @conn[:projects].where(slug: "o-r").update(scanned_at: @now, branch_tips: "{}", remote_heads: "{}")
    @kb.register_session(session: "shop", project: "o-r", type: "lead", launcher: "fullclaude",
by: "lead") unless @kb.open_session("shop")
    id = @cards.fetch(gate)
    @kb.set_owner(id, session: "shop", by: "lead")
    hand_in(id) if gate == "local_human_review"
    try_read { @kb.approve(id, by: "operator") }
    id
  end
end
