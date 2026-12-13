# frozen_string_literal: true

require "test_helper"
require_relative "../support/ci_checks_case"

# The approval gate's answer for an open PR: which PR a step reads, its base, draft, mergeable state and auto-merge.
class CiChecksApprovalTest < Minitest::Test
  include CiChecksCase

  # no git host connected → nothing can be read, so an approval is refused naming why — never "not read
  # yet" (no collector would ever answer it), and nothing is asked of the poller
  def test_approval_is_refused_while_no_git_host_is_connected
    GitHostFixture.none!(@conn)
    step = { from: "human_check", to: "local_merged_pr", then: "deploy_check", name: "Approve", final: false }
    answer = @port.approval_checks(@card, step)
    assert_equal ["blocked", "GitHub not connected — Settings → Git hosts"], answer.values_at(:state, :reason)
    assert_empty @conn[:gh_pr_checks].all
  end

  # a card with no PR assigned asks for "a git host", not GitHub — a Gitea-only setup is not blocked on it
  def test_a_card_with_no_pr_needs_some_git_host_not_github
    step = { from: "human_check", to: "local_merged_pr", then: "deploy_check", name: "Approve", final: false }
    enrol!
    card = @kb.card(@kb.create(slug: "o-r", title: "no PR", by: "lead", column: "doing"))
    GitHostFixture.none!(@conn)
    answer = @port.approval_checks(card, step)
    assert_equal ["blocked", "Git host not connected — Settings → Git hosts"], answer.values_at(:state, :reason)
    @conn[:git_host_connections].insert(provider: "gitea", login: "bot", base_url: "https://gitea.example.test",
                                        token_hint: "…t", author: "t", created_at: 0)
    e = assert_raises(CK::Unavailable) { @port.approval_checks(card, step) }
    assert_equal "card ##{card[:id]} has no local PR assigned (kanban_pr_assign role local)", e.message,
                 "Gitea alone is a git host: the gate reaches the PR check instead of demanding GitHub"
  end

  # the approval gate's port. Not enrolled: every step reads the card's `pr` PR. Enrolled: a non-final step reads
  # the `local` PR; the final step the `public` one; none assigned, one on another repo, or an enrolment without a
  # public repo is said.
  def test_approval_checks_read_the_step_s_pr
    card = @card
    local_step = { from: "human_check", to: "local_merged_pr", then: "deploy_check", name: "Approve", final: false }
    public_step = { from: "public_review", to: "ready", then: "merged", name: "PR approved", final: true }
    assert_equal "unpolled", @port.approval_checks(card, local_step)[:state]
    assert_equal "unpolled", @port.approval_checks(card, public_step)[:state],
                 "not enrolled: the final step reads the card's PR"
    assert_equal [%w[o/r pr:112]], @conn[:gh_pr_checks].select_map(%i[repo ref])

    enrol!
    e = assert_raises(CK::Unavailable) { @port.approval_checks(card, local_step) }
    assert_equal "card ##{@id} has no local PR assigned (kanban_pr_assign role local)", e.message,
                 "enrolled: the `pr` PR is not the local one"
    assign!("local", "https://github.com/o/r_local/pull/112")
    card = @kb.card(@id)
    @port.approval_checks(card, local_step)
    @http.pulls = [PR]
    @poller.run
    blocked = @port.approval_checks(card, public_step)
    assert_equal "blocked", blocked[:state]
    assert_match(/the local PR o\/r_local#112 is still open, not merged into the local repo/, blocked[:reason])
    refute_includes @conn[:gh_pr_checks].select_map(%i[repo ref]), %w[o/r pr:5],
                    "the public PR is not asked before the local PR is merged"
    card = assert_the_public_pr_is_asked_after_the_local_merge(card, public_step)
    assert_equal "the local PR o/r_local#112 was merged before its approval", @port.approval_checks(card, local_step)[:reason],
                 "the first gate needs the local PR open: merged ahead of the operator is refused"
  end

  # the local PR merged: the final step asks for the public PR and reads it → the card as it is then
  def assert_the_public_pr_is_asked_after_the_local_merge(card, public_step)
    @http.pulls = [PUB, PR.merge("state" => "closed", "merged_at" => "2026-11-09T10:00:00Z")]
    @poller.run
    e = assert_raises(CK::Unavailable) { @port.approval_checks(card, public_step) }
    assert_equal "card ##{@id} has no public PR assigned (kanban_pr_assign role public)", e.message,
                 "merged, no public PR assigned: refused, no branch name guessed"
    assign!("public", "https://github.com/o/r/pull/5")
    card = @kb.card(@id)
    assert_equal "unpolled", @port.approval_checks(card, public_step)[:state], "merged: now the public PR is asked"
    assert_includes @conn[:gh_pr_checks].select_map(%i[repo ref]), %w[o/r pr:5]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now - 5) }]
    @poller.run
    assert(@http.requests.any? { |u| u.end_with?("/repos/o/r/pulls/5") })
    assert_equal({ number: 5, state: "success", finished_at: @now - 5, head: "abc", base: "main", draft: false,
                   merge_state: "clean", auto_merge: false, builds: [CI_URL], detail: "passed: jenkins/ci", },
                 @port.approval_checks(card, public_step))
    card
  end

  # the PR must be based on its side's branch (local → guard.localBranch, public → guard.publicBase's);
  # a stacked or retargeted PR is refused, and an enrolment that names no base refuses, never lets any base through
  def test_a_pr_not_on_its_base_branch_is_flagged_and_gated
    row = local_gate(PR.merge("base" => { "ref" => "feature/live-agent-status" }))
    assert_equal({ number: 112, state: "blocked", finished_at: nil,
                   reason: "the local PR #112 is based on feature/live-agent-status, not local", }, row)
    @http.pulls = [PR]
    @poller.run
    assert_equal "success", @port.approval_checks(@kb.card(@id), LOCAL_STEP)[:state]

    # the public step: the public PR on main, not on a stacked branch
    assign!("public", "https://github.com/o/r/pull/5")
    @http.pulls = [PUB.merge("base" => { "ref" => "feature/x" }),
                   PR.merge("state" => "closed", "merged_at" => "2026-11-09T10:00:00Z"),]
    2.times { @port.approval_checks(@kb.card(@id), PUBLIC_STEP); @poller.run } # the local merge, then the public PR
    assert_equal "the public PR #5 is based on feature/x, not main",
                 @port.approval_checks(@kb.card(@id), PUBLIC_STEP)[:reason]

    @conn[:projects].where(slug: "o-r").update(public_base: nil, local_error: "guard.publicBase is not set")
    e = assert_raises(CK::Unavailable) { @port.approval_checks(@kb.card(@id), PUBLIC_STEP) }
    assert_equal "card ##{@id}: the public PR o/r's base branch is not known: guard.publicBase is not set", e.message
  end

  # a sub-board's PR targets the sub-board's branch (boards.branch), whatever side or enrolment: on its own repo's
  # base it is refused, on the epic branch it is approved
  def test_a_sub_board_cards_pr_must_be_based_on_the_epic_branch
    @port = CK::Port.new(db: @conn, projects: ->(s) { @conn[:projects].where(slug: s).first },
                         approvals: ->(s) { CK.steps(@kb.board_of(s)) }, launcher: @launcher, sub_branch: ->(_) { "epic/x" },
                         stale_after: 180, wanted_for: 600, clock: -> { @now })
    row = local_gate(PR) # based on `local`, the enrolment's branch
    assert_equal "the local PR #112 is based on local, not epic/x", row[:reason]
    assert_equal "blocked", row[:state]
    @http.pulls = [PR.merge("base" => { "ref" => "epic/x" })]
    @poller.run
    assert_equal "success", @port.approval_checks(@kb.card(@id), LOCAL_STEP)[:state]
    # not enrolled: the card's `pr` PR is held to the epic branch too, where any base passed before
    @conn[:projects].where(slug: "o-r").update(local_mode: nil)
    assign!("pr", "https://github.com/o/r/pull/112")
    @http.pulls = [PR]
    2.times { @port.approval_checks(@kb.card(@id), LOCAL_STEP); @poller.run }
    assert_equal "the PR #112 is based on local, not epic/x", @port.approval_checks(@kb.card(@id), LOCAL_STEP)[:reason]
  end

  # the middle steps of a plain project read each PR as it stands: a sub-board's card is held to the epic
  # branch there too
  def test_a_sub_board_cards_pr_is_held_to_the_epic_branch_on_a_middle_step_too
    @port = CK::Port.new(db: @conn, projects: ->(s) { @conn[:projects].where(slug: s).first },
                         approvals: ->(s) { CK.steps(@kb.board_of(s)) }, launcher: @launcher, sub_branch: ->(_) { "epic/x" },
                         stale_after: 180, wanted_for: 600, clock: -> { @now })
    middle = { from: "somewhere_between", to: "further_on", then: nil, name: "Middle", final: false }
    @conn[:projects].where(slug: "o-r").update(local_mode: nil)
    assign!("pr", "https://github.com/o/r/pull/112")
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now - 5) }]
    2.times { @port.approval_checks(@kb.card(@id), middle); @poller.run }
    assert_equal "the PR #112 is based on local, not epic/x", @port.approval_checks(@kb.card(@id), middle)[:reason]
    @http.pulls = [PR.merge("base" => { "ref" => "epic/x" })]
    @poller.run
    assert_equal "success", @port.approval_checks(@kb.card(@id), middle)[:state]
  end

  # the CI poll read a draft's checks like any PR's: a green draft could be approved
  def test_approval_refuses_a_draft_pr
    row = local_gate(PR.merge("draft" => true))
    assert_equal "blocked", row[:state]
    assert_equal "the local PR #112 is a draft", row[:reason]
    # a plain project's PR too (any base): its `pr` PR (o/r#112, assigned in setup)
    @conn[:projects].where(slug: "o-r").update(local_mode: nil)
    @port.approval_checks(@kb.card(@id), LOCAL_STEP)
    @poller.run
    assert_equal "the PR #112 is a draft", @port.approval_checks(@kb.card(@id), LOCAL_STEP)[:reason]
    assert_equal "success", @port.pr_checks(@kb.card(@id))[:state], "the idle watch still reads its checks"
  end

  # conflicts are NOT refused: the green answer carries rebase: with the base and the base commit, the engine accepts
  # the approval marked needs rebase; GitHub's mergeable null (it is still computing) refuses nothing at the operator's
  # Approve (both answers are approvable) and is not read yet at a handoff, for an approved card and for one marked
  # needs rebase — never guessed either way; behind is NOT refused (the working branch moves on every merge — a
  # conflict never parks a card)
  def test_mergeable_state_is_tagged_and_null_is_computing
    sha = "b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0"
    dirty = PR.merge("mergeable" => false, "mergeable_state" => "dirty", "base" => { "ref" => "local", "sha" => sha })
    row = local_gate(dirty)
    assert_equal ["success", { state: "conflicts", base: "local", base_sha: sha }], row.values_at(:state, :rebase)
    assert_nil row[:reason]
    # red CI still refuses first: the engine never sees the rebase: of a red answer as approvable
    @http.statuses = [{ "state" => "failure", "updated_at" => finish_at(@now - 5) }]
    @poller.run
    assert_equal "failure", @port.approval_checks(@kb.card(@id), LOCAL_STEP)[:state]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now - 5) }]
    assert_a_conflict_not_fully_read_or_with_auto_merge_refuses(dirty)
    # rebased: clean again → no rebase:
    @http.pulls = [PR.merge("base" => { "ref" => "local", "sha" => sha })]
    @poller.run
    assert_nil @port.approval_checks(@kb.card(@id), LOCAL_STEP)[:rebase]
    @http.pulls = [PR.merge("mergeable_state" => "behind")]
    @poller.run
    assert_equal %w[success behind], @port.approval_checks(@kb.card(@id), LOCAL_STEP).values_at(:state, :merge_state),
                 "behind: approvable, the rail warns"
    { { "mergeable" => nil, "mergeable_state" => "unknown" } =>
        "GitHub is still computing whether the local PR #112 merges cleanly (asked now — try again in a minute)",
      { "mergeable" => true, "mergeable_state" => "unknown" } =>
        "GitHub is still computing whether the local PR #112 merges cleanly (asked now — try again in a minute)", }
      .each do |fields, reason|
        assert_computing_waits_except_at_the_approve(fields, reason)
      end
    assert_githubs_mergeable_word_is_kept
  end

  def assert_computing_waits_except_at_the_approve(fields, reason)
    @http.pulls = [PR.merge(fields)]
    @poller.run
    card = @kb.card(@id)
    at_approve = @port.approval_checks(card, LOCAL_STEP)
    assert_equal %w[success computing], at_approve.values_at(:state, :merge_state), "the Approve goes on"
    assert_nil at_approve[:rebase], "nothing known to rebase onto"
    { "a handoff" => card.merge(handoff_ci_url: "https://ci.example.com/job/r/1/"),
      "an approved card" => card.merge(approved_at: @now),
      "a card marked needs rebase" => card.merge(needs_rebase: { "state" => "conflicts" }), }.each do |who, asked|
      assert_equal ["unpolled", reason], @port.approval_checks(asked, LOCAL_STEP).values_at(:state, :reason), who
    end
  end

  def assert_githubs_mergeable_word_is_kept
    # mergeable, GitHub's word kept, never "clean": unstable = its checks not all green
    # (CI's call), blocked = branch rules (the board's approval is the review), has_hooks — the gate does not refuse
    # them, as before
    %w[unstable blocked has_hooks].each do |state|
      @http.pulls = [PR.merge("mergeable_state" => state)]
      @poller.run
      assert_equal ["success", state], @port.approval_checks(@kb.card(@id), LOCAL_STEP).values_at(:state, :merge_state),
                   state
    end
    # a value busyyaks does not know is refused with it, never passed as if it merged
    @http.pulls = [PR.merge("mergeable_state" => "some_new_state")]
    @poller.run
    assert_equal ["blocked", "the local PR #112's mergeability is unknown: some_new_state: GitHub answered a state " \
                             "busyyaks does not know",],
                 @port.approval_checks(@kb.card(@id), LOCAL_STEP).values_at(:state, :reason)
  end

  def assert_a_conflict_not_fully_read_or_with_auto_merge_refuses(dirty)
    # a conflicting row whose base commit was not read (GitHub gave none) is refused as not read, never guessed
    @http.pulls = [dirty.merge("base" => { "ref" => "local" })]
    @poller.run
    assert_equal ["unpolled", "the local PR #112 has conflicts with local; its base commit is not read yet (asked now " \
                             "— try again in a minute)",],
                 @port.approval_checks(@kb.card(@id), LOCAL_STEP).values_at(:state, :reason)
    # auto-merge on a conflicting PR still refuses (its own reason)
    @http.pulls = [dirty.merge("auto_merge" => {})]
    @poller.run
    assert_match(/has GitHub auto-merge on/, @port.approval_checks(@kb.card(@id), LOCAL_STEP)[:reason])
  end

  # with GitHub's auto-merge on, GitHub would merge on green CI without the board's approval —
  # refused, saying how to turn it off; off again → approvable
  def test_approval_refuses_a_pr_with_auto_merge_on
    row = local_gate(PR.merge("auto_merge" => { "merge_method" => "squash", "enabled_by" => { "login" => "x" } }))
    assert_equal ["blocked", "the local PR #112 has GitHub auto-merge on: GitHub would merge it on green CI without " \
                             "the board's approval — turn it off (gh pr merge --disable-auto 112 -R o/r_local)",],
                 row.values_at(:state, :reason)
    @http.pulls = [PR]
    @poller.run
    assert_equal "success", @port.approval_checks(@kb.card(@id), LOCAL_STEP)[:state]
    # a plain project's PR names its own repo: its `pr` PR (o/r#112, assigned in setup)
    @http.pulls = [PR.merge("auto_merge" => {})]
    @conn[:projects].where(slug: "o-r").update(local_mode: nil)
    @port.approval_checks(@kb.card(@id), LOCAL_STEP)
    @poller.run
    assert_match(/turn it off \(gh pr merge --disable-auto 112 -R o\/r\)\z/,
                 @port.approval_checks(@kb.card(@id), LOCAL_STEP)[:reason])
  end

  # a row the github service answered before it read draft / base / mergeable (before this change was deployed) is not
  # approved on what it does not hold
  def test_a_row_read_before_the_merge_fields_is_not_approved
    local_gate(PR)
    @conn[:gh_pr_checks].update(base: nil, draft: nil, merge_state: nil)
    assert_equal "the local PR #112's draft / base / mergeable state is not read yet (asked now — try again in a minute)",
                 @port.approval_checks(@kb.card(@id), LOCAL_STEP)[:reason]
  end

  def test_public_step_needs_a_local_pr_and_says_closed_unmerged
    enrol!
    step = { from: "public_review", to: "ready", then: "merged", name: "PR approved", final: true }
    e = assert_raises(CK::Unavailable) { @port.approval_checks(@card, step) }
    assert_match(/card ##{@id} has no local PR assigned/, e.message)
    assign!("local", "https://github.com/o/r_local/pull/112")
    card = @kb.card(@id)
    assert_match(/local PR o\/r_local#112 is not read yet/, @port.approval_checks(card, step)[:reason])
    @http.pulls = [PR.merge("state" => "closed", "merged_at" => nil)]
    @poller.run
    assert_equal "the local PR o/r_local#112 closed without merging (why not read yet)",
                 @port.approval_checks(card, step)[:reason]
  end

  # the local PR is the assigned one — never a PR in pr_url or in a handoff's text
  def test_the_local_pr_is_never_read_from_pr_url_or_handoffs
    enrol!
    step = { from: "public_human_review", to: "awaiting_merge", then: "done", name: "Approve", final: true }
    @conn[:card_activity].insert(card_id: @id, kind: "handoff", author: "reviewer", created_at: @now,
                                 body: "handed to Local: Human review: PR https://github.com/o/r_local/pull/112 · CI https://ci.example.com/1")
    @conn[:cards].where(id: @id).update(pr_url: "https://github.com/o/r_local/pull/112")
    e = assert_raises(CK::Unavailable) { @port.approval_checks(@kb.card(@id), step) }
    assert_equal "card ##{@id} has no local PR assigned (kanban_pr_assign role local)", e.message
    assert_equal 0, @conn[:gh_pr_checks].count
  end
end
