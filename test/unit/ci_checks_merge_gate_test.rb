# frozen_string_literal: true

require "test_helper"
require_relative "../support/ci_checks_case"

# The gates around a merge: the merge commit's CI, several PRs on one step, a PR closed or merged ahead of its gate.
class CiChecksMergeGateTest < Minitest::Test
  include CiChecksCase

  def test_local_deploy_check_reads_the_merge_commits_ci
    card, first, deploy = local_steps
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @port.approval_checks(card, first)
    @poller.run
    assert_equal "success", @port.approval_checks(card, first)[:state], "first gate: the open local PR is green"
    assert_match(/the local PR o\/r_local#112 is still open/, @port.approval_checks(card, deploy)[:reason])
    @http.pulls = [MERGED]
    @poller.run
    assert_equal "unpolled", @port.approval_checks(card, deploy)[:state], "merged: the merge commit's CI is asked"
    @http.statuses_by_sha["m1" * 20] = [{ "state" => "pending", "updated_at" => finish_at(@now) }]
    @poller.run
    pending = @port.approval_checks(card, deploy)
    assert_equal "CI for the local PR o/r_local#112 merge is pending: merge commit m1m1m1m: running: jenkins/ci",
                 pending[:reason]
    refute pending.key?(:head), "a running merge CI pins no head — the Deploy check handoff still waits for green"
    assert(@http.requests.any? { |u| u.include?("/repos/o/r_local/commits/#{'m1' * 20}/status?") }, "the merge commit")
    @http.statuses_by_sha["m1" * 20] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @poller.run
    assert_equal [112, "success"], @port.approval_checks(card, deploy).values_at(:number, :state)
    assert_equal "the local PR o/r_local#112 was merged before its approval", @port.approval_checks(card, first)[:reason]
  end

  # the merge commit's CI queued is said queued (its state stays pending for the engine), in words that name the CI
  # and not Jenkins
  def test_a_queued_merge_commit_ci_is_said_queued
    card, _first, deploy = local_steps
    @http.pulls = [PR]
    @port.approval_checks(card, deploy)
    @poller.run
    @http.pulls = [MERGED]
    @poller.run
    @port.approval_checks(card, deploy) # asks the merge commit's CI
    @http.runs = [{ "id" => 1, "status" => "queued", "started_at" => finish_at(@now - 30), "completed_at" => nil }]
    @poller.run
    queued = @port.approval_checks(card, deploy)
    assert_equal "pending", queued[:state]
    assert_equal "CI for the local PR o/r_local#112 merge is queued: merge commit m1m1m1m: queued since " \
                 "#{finish_at(@now - 30)}: jenkins/ci", queued[:reason]
  end

  # a project that is NOT enrolled (its `pr` PRs) on a board whose workflow merges before a later gate (e.g.
  # Staging: Merged → Staging: Deploy check): a step between the first and the final reads each PR as it stands — still
  # open = its head's CI, as before (a review gate before the merge is unchanged); merged = its MERGE commit's CI, green
  # passes, red and pending refuse; the board's first step still leaves out a PR merged ahead of it
  def test_a_plain_projects_post_merge_gate_reads_the_merge_commits_ci
    # its gates ask CI; o-r has no enrolment
    a_second_earlier { @kb.board_save("o-r", GreenCi.fixture("local_v4"), by: "operator") }
    first, deploy = CK.steps(@kb.board_of("o-r"))
    card = @kb.card(@id)
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "failure", "updated_at" => finish_at(@now) }]
    @port.approval_checks(card, deploy)
    @poller.run
    assert_equal [112, "failure"], @port.approval_checks(card, deploy).values_at(:number, :state), "open: its head, red"
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @poller.run
    assert_equal [112, "success", "abc"], @port.approval_checks(card, deploy).values_at(:number, :state, :head),
                 "open: its head, green — a middle step before the merge passes as it did"
    @http.pulls = [MERGED]
    @poller.run
    assert_equal "unpolled", @port.approval_checks(card, deploy)[:state], "merged: its merge commit's CI is asked"
    { "pending" => "pending", "failure" => "failure", "success" => "success" }.each do |status, state|
      @http.statuses_by_sha["m1" * 20] = [{ "state" => status, "updated_at" => finish_at(@now) }]
      @poller.run
      assert_equal [112, state], @port.approval_checks(card, deploy).values_at(:number, :state), status
    end
    assert(@http.requests.any? { |u| u.include?("/repos/o/r/commits/#{'m1' * 20}/status?") }, "the merge commit")
    assert_nil @port.approval_checks(card, first), "the first step: a PR merged ahead of it is left out → nothing to " \
                                                   "approve on (the engine refuses: no PR whose checks could be read)"
  end

  # a closed-unmerged or unknown PR among several is never dropped — the final step's public PRs and a
  # plain project's `pr` PRs: only a merged one is left out; every head is said in full form (7 chars each)
  def test_a_closed_pr_among_several_blocks_the_step
    card, = local_steps
    public_step = CK.steps(@kb.board_of("o-r")).last
    assign!("public", "https://github.com/o/r/pull/5")
    assign!("public", "https://github.com/o/r/pull/6")
    card = @kb.card(@id)
    @http.pulls = [MERGED, PUB.merge("head" => { "sha" => "a" * 40 }),
                   PR.merge("number" => 6, "state" => "closed", "merged_at" => nil),]
    @http.statuses_by_sha["a" * 40] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    2.times do
      @port.approval_checks(card, public_step)
      @poller.run
    end
    assert_equal ["blocked", "the PR o/r#6 closed without merging (why not read yet)"],
                 @port.approval_checks(card, public_step).values_at(:state, :reason), "one green, one closed → refused"
    @http.pulls = [MERGED, PUB.merge("head" => { "sha" => "a" * 40 }),
                   PR.merge("number" => 6, "state" => "closed", "merged_at" => "2026-11-10T10:00:00Z"),]
    @poller.run
    assert_equal "success", @port.approval_checks(card, public_step)[:state], "a merged public PR is done: left out"
    @http.pulls = [MERGED, PUB.merge("head" => { "sha" => "a" * 40 })]
    @poller.run
    assert_equal "the PR o/r#6 was not found", @port.approval_checks(card, public_step)[:reason]
  end

  def test_a_plain_projects_pr_prs_block_on_a_closed_one_and_say_every_head
    step = { from: "human_check", to: "ready", then: "merged", name: "Approve", final: false }
    assign!("pr", "https://github.com/o/r/pull/7")
    card = @kb.card(@id)
    @http.pulls = [PR.merge("head" => { "sha" => "a" * 40 }), PR.merge("number" => 7, "head" => { "sha" => "b" * 40 })]
    @http.statuses_by_sha["a" * 40] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @http.statuses_by_sha["b" * 40] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @port.approval_checks(card, step)
    @poller.run
    green = @port.approval_checks(card, step)
    assert_equal ["success", "#{'a' * 40}+#{'b' * 40}"], green.values_at(:state, :head)
    assert_match(/ci_url https:\/\/x\/ is not the build of aaaaaaa\+bbbbbbb /,
                 @port.approval_checks(card.merge(handoff_ci_url: "https://x/"), step)[:reason], "every head, shortened")
    @http.pulls = [PR.merge("head" => { "sha" => "a" * 40 }), PR.merge("number" => 7, "state" => "closed", "merged_at" => nil)]
    @poller.run
    assert_equal ["blocked", "the PR o/r#7 closed without merging (why not read yet)"],
                 @port.approval_checks(card, step).values_at(:state, :reason)
    assert_equal "PR o/r#7 closed without merging (why not read yet)", @port.pr_checks(@kb.card(@id))[:reason],
                 "the idle watch says a closed PR too, naming its repo"
  end

  # several PRs, every one green or still running → the running answer pins every head and names every build
  # (a handoff pins them all; one head would read "new commits since the handoff" once green). One PR with no check
  # reported → no head: the engine refuses the handoff.
  def test_several_running_prs_pin_every_head_or_none
    card, first, = local_steps
    insert_the_engine_project(local_base: "local")
    assign!("local", "https://github.com/o/eng_local/pull/91")
    card = @kb.card(@id)
    @http.pulls = [PR, PR.merge("number" => 91, "head" => { "sha" => "def" })]
    @http.statuses_by_sha["abc"] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @http.statuses_by_sha["def"] = [{ "state" => "pending", "updated_at" => finish_at(@now) }]
    @port.approval_checks(card, first)
    @poller.run
    assert_equal ["pending", "o/eng_local PR #91: CI is still running", "abc+def", [CI_URL, CI_URL]],
                 @port.approval_checks(card, first).values_at(:state, :reason, :head, :builds)
    @http.statuses_by_sha["abc"] = [{ "state" => "pending", "updated_at" => finish_at(@now) }]
    @http.statuses_by_sha["def"] = []
    @poller.run
    assert_equal ["pending", nil], @port.approval_checks(card, first).values_at(:state, :head)
  end

  # a card that changes two repos (busyyaks + the engine it vendors) holds a local PR on each; every one
  # must be green — the first that is not is said with its repo; all green → one answer with both heads and builds
  def test_every_local_pr_of_the_step_must_be_green
    card, first, deploy = local_steps
    insert_the_engine_project(local_base: "local")
    assign!("local", "https://github.com/o/eng_local/pull/91")
    card = @kb.card(@id)
    engine = PR.merge("number" => 91, "head" => { "sha" => "def" })
    eng_ci = "https://ci.example.com/job/eng/7/"
    @http.pulls = [PR, engine]
    @http.statuses_by_sha["abc"] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @http.statuses_by_sha["def"] = [{ "state" => "pending", "updated_at" => finish_at(@now) }]
    @port.approval_checks(card, first)
    @poller.run
    assert_equal ["pending", "o/eng_local PR #91: CI is still running"],
                 @port.approval_checks(card, first).values_at(:state, :reason)
    @http.statuses_by_sha["def"] = [{ "state" => "success", "updated_at" => finish_at(@now), "target_url" => eng_ci }]
    @poller.run
    green = @port.approval_checks(card, first)
    assert_equal ["success", "abc+def", [CI_URL, eng_ci]], green.values_at(:state, :head, :builds)
    assert_equal "success", @port.approval_checks(card.merge(handoff_ci_url: eng_ci), first)[:state],
                 "a handoff's ci_url may be the build of any of the PRs' heads"
    assert_match(/ci_url https:\/\/ci.example.com\/x\/ is not the build of abc\+def/,
                 @port.approval_checks(card.merge(handoff_ci_url: "https://ci.example.com/x/"), first)[:reason])
    assert_the_deploy_step_needs_every_local_merge(card, first, deploy, engine)
  end

  # the engine's local PR `engine` is green and still open; the card's own one merges first
  def assert_the_deploy_step_needs_every_local_merge(card, first, deploy, engine)
    @http.pulls = [MERGED, engine]
    @http.statuses_by_sha["m1" * 20] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    2.times do # the merges are read, then the merge commit's CI is asked
      @port.approval_checks(card, deploy)
      @poller.run
    end
    assert_equal "the local PR o/eng_local#91 is still open, not merged into the local repo",
                 @port.approval_checks(card, deploy)[:reason], "the deploy step needs every local PR merged"
    assert_equal "the local PR o/r_local#112 was merged before its approval", @port.approval_checks(card, first)[:reason]
    # both merged, both merge commits green → the deploy step passes
    @http.pulls = [MERGED, engine.merge("state" => "closed", "merged_at" => "2026-11-09T11:00:00Z",
                                        "merge_commit_sha" => "m2" * 20, "base" => { "ref" => "local" }),]
    @http.statuses_by_sha["m2" * 20] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    2.times do
      @port.approval_checks(card, deploy)
      @poller.run
    end
    assert_equal "success", @port.approval_checks(card, deploy)[:state], "every local PR merged, every merge CI green"
  end

  # the engine card PRs vendor: another enrolled project, its working branch `local_base`
  def insert_the_engine_project(local_base:)
    @conn[:projects].insert(slug: "o-eng", path: "/projects/eng", remote: "git@github.com:o/eng_local.git",
                            pr_remote: "git@github.com:o/eng_local.git", own: true, commits_window: 0, mine_window: 0,
                            dirty: 0, scanned_at: 0, local_mode: "own", local_repo: "git@github.com:o/eng_local.git",
                            public_repo: "git@github.com:o/eng.git", public_head: "git@github.com:o/eng.git",
                            local_base: local_base, public_base: "main")
  end

  # a local PR on another enrolled project's repo (the engine the card vendors) is based on THAT
  # project's working branch, never the card's own project's; a repo no enrolment names refuses, never any base
  def test_a_local_pr_on_another_projects_repo_is_based_on_that_projects_branch
    card, first, = local_steps
    insert_the_engine_project(local_base: "main")
    assign!("local", "https://github.com/o/eng_local/pull/91")
    card = @kb.card(@id)
    @http.pulls = [PR, PR.merge("number" => 91, "head" => { "sha" => "def" }, "base" => { "ref" => "local" })]
    @http.statuses_by_sha["abc"] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @http.statuses_by_sha["def"] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @port.approval_checks(card, first)
    @poller.run
    assert_equal ["blocked", "o/eng_local the local PR #91 is based on local, not main"],
                 @port.approval_checks(card, first).values_at(:state, :reason),
                 "the engine PR on the card's own project's base is refused: its own project works on main"
    @http.pulls = [PR, PR.merge("number" => 91, "head" => { "sha" => "def" }, "base" => { "ref" => "main" })]
    @poller.run
    assert_equal ["success", "abc+def"], @port.approval_checks(card, first).values_at(:state, :head)
    @conn[:projects].where(slug: "o-eng").update(local_base: nil, local_error: "guard.localBranch is not set")
    e = assert_raises(CK::Unavailable) { @port.approval_checks(card, first) }
    assert_equal "card ##{@id}: the local PR o/eng_local's base branch is not known: guard.localBranch is not set",
                 e.message
    @conn[:projects].where(slug: "o-eng").delete
    e = assert_raises(CK::Unavailable) { @port.approval_checks(card, first) }
    assert_equal "card ##{@id}: the local PR o/eng_local's base branch is not known: o/eng_local is the local repo " \
                 "of no enrolled project", e.message
  end

  # a card approved with needs rebase whose PR then MERGED (the agent merged before a watch
  # pass cleared the mark) is answered with the merge commit's CI — never "no PR", which would hold it for good; an
  # unmarked card's merged PR is answered as before (nil = no open PR)
  def test_a_marked_card_whose_pr_merged_is_answered_by_its_merge_commit
    enrol!
    @conn[:projects].where(slug: "o-r").update(local_mode: nil)
    assign!("pr", "https://github.com/o/r/pull/112") # a plain project's PR is on its own repo
    @http.pulls = [MERGED]
    @http.statuses_by_sha["m1" * 20] = [{ "state" => "pending", "updated_at" => finish_at(@now) }]
    card = @kb.card(@id)
    marked = card.merge(needs_rebase: { "base" => "local", "base_sha" => "b0" * 20, "state" => "conflicts" })
    @port.approval_checks(card, LOCAL_STEP)
    @poller.run
    assert_nil @port.approval_checks(card, LOCAL_STEP), "unmarked: a merged PR is no open PR, as before"
    assert_equal "unpolled", @port.approval_checks(marked, LOCAL_STEP)[:state], "marked: its merge commit's CI is asked"
    @poller.run
    assert_equal "pending", @port.approval_checks(marked, LOCAL_STEP)[:state]
    assert_match(%r{\ACI for the PR o/r#112 merge is pending: merge commit m1m1m1m},
                 @port.approval_checks(marked, LOCAL_STEP)[:reason])
    @http.statuses_by_sha["m1" * 20] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @poller.run
    assert_equal [112, "success"], @port.approval_checks(marked, LOCAL_STEP).values_at(:number, :state)
  end

  # the public final step: a marked card whose public PR merged is answered by that merge's CI on
  # the public repo; unmarked → the merged public PR is no open PR, as before
  def test_a_marked_card_whose_public_pr_merged_is_answered_by_its_merge_commit
    enrol!
    assign!("local", "https://github.com/o/r_local/pull/112")
    assign!("public", "https://github.com/o/r/pull/5")
    merged_pub = PUB.merge("state" => "closed", "merged_at" => "2026-11-09T11:00:00Z", "merge_commit_sha" => "p5" * 20)
    @http.pulls = [merged_pub, MERGED]
    @http.statuses_by_sha["p5" * 20] = [{ "state" => "failure", "updated_at" => finish_at(@now) }]
    card = @kb.card(@id)
    marked = card.merge(needs_rebase: { "base" => "main", "base_sha" => "b0" * 20, "state" => "conflicts" })
    3.times do # the local merge, the public PR, then its merge commit's CI
      @port.approval_checks(marked, PUBLIC_STEP)
      @poller.run
    end
    assert_nil @port.approval_checks(card, PUBLIC_STEP), "unmarked: a merged public PR is no open PR, as before"
    red = @port.approval_checks(marked, PUBLIC_STEP)
    assert_equal ["failure", 5], red.values_at(:state, :number)
    assert_match(%r{\ACI for the public PR o/r#5 merge is failure: merge commit p5p5p5p}, red[:reason])
    assert(@http.requests.any? { |u| u.include?("/repos/o/r/commits/#{'p5' * 20}/status?") }, "on the public repo")
    @http.statuses_by_sha["p5" * 20] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @poller.run
    assert_equal [5, "success"], @port.approval_checks(marked, PUBLIC_STEP).values_at(:number, :state)
  end

  # Jenkins coalesces the working branch's builds: a merge commit with no checks of its own passes on the branch HEAD's
  # green jenkins/ci only when that head CONTAINS it (compare: ahead / identical); otherwise refused naming both shas.
  def test_a_coalesced_merge_commit_passes_on_a_green_head_that_contains_it
    card, _first, deploy = local_steps
    @http.pulls = [MERGED]
    @http.statuses_by_sha["m1" * 20] = []
    @http.heads["local"] = "h2" * 20
    @http.statuses_by_sha["h2" * 20] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @http.compare = "diverged"
    2.times do # the local PR's merge is read first, then its merge commit's CI is asked
      @port.approval_checks(card, deploy)
      @poller.run
    end
    assert_equal "CI for the local PR o/r_local#112 merge is nochecks: merge commit m1m1m1m has no checks and local " \
                 "head h2h2h2h does not contain it (compare: diverged)", @port.approval_checks(card, deploy)[:reason]
    @http.compare = "ahead"
    @poller.run
    assert_equal [112, "success"], @port.approval_checks(card, deploy).values_at(:number, :state)
    assert_equal "merge commit m1m1m1m has no checks of its own; read local head h2h2h2h, which contains it: " \
                 "passed: jenkins/ci",
                 @conn[:gh_pr_checks].where(ref: "merge:112").get(:detail)
    assert(@http.requests.any? { |u| u.end_with?("/repos/o/r_local/compare/#{'m1' * 20}...#{'h2' * 20}") })
    @http.statuses_by_sha["h2" * 20] = [{ "state" => "failure", "updated_at" => finish_at(@now) }]
    @poller.run
    red = @port.approval_checks(card, deploy)
    assert_match(/merge is failure: merge commit m1m1m1m has no checks of its own; read local head h2h2h2h/, red[:reason])
    assert_equal "failure", red[:state], "red stays red (the gate watch pings the owner on state failure)"
    @http.heads["local"] = "m1" * 20 # the merge commit is the head and has no checks yet
    @poller.run
    assert_match(/merge is nochecks: merge commit m1m1m1m \(the head of local\) has no checks/,
                 @port.approval_checks(card, deploy)[:reason])
  end

  # approved, merged, deployed, then moved back into the first gate — the merged local PR is not "merged
  # before its approval" when an approve of the first step follows the newest handoff into it: the merge commit's CI
  # answers instead
  def test_the_first_gate_passes_a_merged_pr_approved_after_its_handoff
    card, first, = local_steps
    @http.pulls = [MERGED]
    @http.statuses_by_sha["m1" * 20] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @port.approval_checks(card, first)
    @poller.run
    assert_equal "the local PR o/r_local#112 was merged before its approval", @port.approval_checks(card, first)[:reason],
                 "no handoff, no approval: refused"
    handoff = ->(n) { "handed to Local: Human review: PR https://github.com/o/r_local/pull/#{n} · CI https://ci.example.com/1" }
    log = ->(kind, body) { @conn[:card_activity].insert(card_id: @id, kind: kind, author: "x", created_at: @now, body: body) }
    log.call("approve", "approved Local: Human review → Local: Merged")
    log.call("handoff", handoff.call(112))
    assert_equal "the local PR o/r_local#112 was merged before its approval", @port.approval_checks(card, first)[:reason],
                 "an approve older than the handoff of this PR approved nothing of it"
    log.call("approve", "approved Local: Human review → Local: Merged")
    log.call("handoff", "handed to Local: Deploy check: PR https://github.com/o/r_local/pull/112") # the deploy receipt
    log.call("approve", "approved Local: Deploy check → Public: Create PR") # another gate's approval approves nothing here
    2.times do # the merge commit's CI is asked, then read
      @port.approval_checks(card, first)
      @poller.run
    end
    assert_equal [112, "success"], @port.approval_checks(card, first).values_at(:number, :state),
                 "a later handoff into another gate does not hide the first step's approval"
    log.call("handoff", handoff.call(112))
    assert_equal "the local PR o/r_local#112 was merged before its approval", @port.approval_checks(card, first)[:reason],
                 "a new handoff into the first gate asks for a new approval"
    log.call("approve", "approved Local: Deploy check → Public: Create PR")
    assert_equal "the local PR o/r_local#112 was merged before its approval", @port.approval_checks(card, first)[:reason],
                 "only an approve of the first step counts"
  end

  # card #762: approved, merged (round 1), deployed, moved back; round 2 adds PRs and hands off again (twice). The round-1
  # PR merged after its approve: its merge commit's CI answers, however many handoffs came since. A merge that came
  # after a newer handoff (round 2 merged ahead of its approval) is still refused, as is one with no merge time read.
  def test_the_first_gate_passes_a_pr_merged_after_an_earlier_rounds_approve
    card, first, = local_steps
    merged_at = Time.iso8601(MERGED["merged_at"]).to_i
    @http.pulls = [MERGED]
    @http.statuses_by_sha["m1" * 20] = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @port.approval_checks(card, first)
    @poller.run
    assert_equal merged_at, @conn[:gh_pr_checks].where(ref: "pr:112").get(:finished_at), "a merged PR keeps when it merged"
    log = ->(at, kind, body) { @conn[:card_activity].insert(card_id: @id, kind: kind, author: "x", created_at: at, body: body) }
    into = "handed to Local: Human review: PR https://github.com/o/r_local/pull/112 · CI https://ci.example.com/1"
    log.call(merged_at - 3600, "handoff", into)
    log.call(merged_at - 600, "approve", "approved Local: Human review → Local: Merged")
    log.call(merged_at + 3600, "handoff", "handed to Local: Deploy check: PR https://github.com/o/r_local/pull/112")
    log.call(merged_at + 7200, "handoff", into) # round 2
    log.call(merged_at + 9000, "handoff", into) # round 3
    2.times do # the merge commit's CI is asked, then read
      @port.approval_checks(card, first)
      @poller.run
    end
    assert_equal [112, "success"], @port.approval_checks(card, first).values_at(:number, :state),
                 "approved before it merged: the newer rounds' handoffs do not unapprove it"
    log.call(merged_at - 60, "handoff", into) # a handoff after the approve, before the merge: merged ahead of it
    assert_equal "the local PR o/r_local#112 was merged before its approval", @port.approval_checks(card, first)[:reason]
  end

  def test_a_merged_pr_with_no_merge_time_read_is_not_taken_as_approved
    card, first, = local_steps
    @http.pulls = [MERGED]
    @port.approval_checks(card, first)
    @poller.run
    @conn[:gh_pr_checks].where(ref: "pr:112").update(finished_at: nil)
    @conn[:card_activity].insert(card_id: @id, kind: "approve", author: "x", created_at: 0,
                                 body: "approved Local: Human review → Local: Merged")
    @conn[:card_activity].insert(card_id: @id, kind: "handoff", author: "x", created_at: 1,
                                 body: "handed to Local: Human review: PR https://github.com/o/r_local/pull/112")
    assert_equal "the local PR o/r_local#112 was merged before its approval", @port.approval_checks(card, first)[:reason]
  end

  def test_the_first_gate_says_closed_without_merging
    card, first, = local_steps
    @http.pulls = [PR.merge("state" => "closed", "merged_at" => nil)]
    @port.approval_checks(card, first)
    @poller.run
    assert_equal "the local PR o/r_local#112 closed without merging (why not read yet)",
                 @port.approval_checks(card, first)[:reason]
    @http.events = [{ "event" => "head_ref_deleted" }, { "event" => "closed", "actor" => { "login" => "robertziel" } }]
    @states.run
    assert_equal "the local PR o/r_local#112 closed without merging (head deleted)",
                 @port.approval_checks(card, first)[:reason]
  end
end
