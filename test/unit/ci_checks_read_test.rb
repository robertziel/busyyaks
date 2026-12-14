# frozen_string_literal: true

require "test_helper"
require_relative "../support/ci_checks_case"

# CI read correctness.
class CiChecksReadTest < Minitest::Test
  include CiChecksCase

  # one row the poller cannot read — GitHub's error or any other (a body of a shape it does not expect) — is stored on
  # that row; the rows after it are still answered
  def test_one_bad_row_does_not_abort_the_ci_batch
    @http.pulls = [PR, { "number" => 113, "state" => "open", "head" => "not a mapping" }]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @conn[:gh_pr_checks].insert(repo: "o/r", ref: "pr:113", requested_at: @now) # first: it fails before 112 is read
    @conn[:gh_pr_checks].insert(repo: "o/r", ref: "pr:114", requested_at: @now) # GitHub: no such PR → "none"
    @conn[:gh_pr_checks].insert(repo: "o/r", ref: "pr:112", requested_at: @now)
    assert_equal 3, @poller.run
    rows = @conn[:gh_pr_checks].to_hash(:ref)
    assert_match(/\ATypeError: /, rows["pr:113"][:error])
    assert_nil rows["pr:113"][:checked_at]
    assert_equal %w[none success], [rows["pr:114"][:state], rows["pr:112"][:state]]
    assert_equal [nil, nil], [rows["pr:114"][:error], rows["pr:112"][:error]]
    assign!("pr", "https://github.com/o/r/pull/113")
    e = assert_raises(CK::Unavailable) { @port.pr_checks(@kb.card(@id)) }
    assert_match(%r{\AGitHub check poll for o/r pr:113 failed: TypeError: }, e.message)
  end

  # every page of a check list GitHub counts is read; a list it counts but does not hand over whole is refused, never
  # taken for green
  def test_check_runs_beyond_one_page_are_read_or_refused
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @http.runs = Array.new(150) do |i|
      { "name" => i == 149 ? "jenkins/ci" : "lint-#{i}", "status" => "completed",
        "conclusion" => i == 149 ? "failure" : "success", "completed_at" => finish_at(@now), }
    end
    @port.pr_checks(@card)
    @poller.run
    assert_equal "failure", @port.pr_checks(@card)[:state], "the required run on page 2 was read"
    assert(@http.requests.any? { |u| u.end_with?("/check-runs?per_page=100&page=2") })
    @http.short_by = 1 # GitHub counts one more than it hands over
    @now += 60
    @poller.run
    e = assert_raises(CK::Unavailable) { @port.pr_checks(@card) }
    assert_match(/GitHub counts 2 statuses but 1 were read \(page 1 was short\)/, e.message)
  end

  # a REQUIRED check pending longer than ci.max_pending_minutes is stuck: the gate says so with the context and the
  # time, and the owner is pinged once for that build (finished_at = the moment it became stuck)
  def test_a_check_pending_too_long_is_stuck
    @http.pulls = [PR]
    started = @now - 3540 # 59 min ago
    @http.statuses = [{ "state" => "pending", "updated_at" => finish_at(started) }]
    @port.pr_checks(@card)
    @poller.run
    assert_equal "pending", @port.pr_checks(@card)[:state]
    @now += 120 # 61 min
    @poller.run
    got = @port.pr_checks(@card)
    assert_equal ["stuck", started + 3600], got.values_at(:state, :finished_at)
    assert_equal "PR #112: CI stuck — jenkins/ci pending since #{finish_at(started)}, over ci.max_pending_minutes 60",
                 got[:reason]
    @http.statuses = [{ "context" => "slow-docs", "state" => "pending", "updated_at" => finish_at(started) },
                      { "state" => "success", "updated_at" => finish_at(@now) },]
    @now += 60
    @poller.run
    assert_equal "success", @port.pr_checks(@card)[:state], "an informational check is never stuck"

    # in a gate: held, and one ping to the owner for the stuck build
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    handoff!
    @http.statuses = [{ "state" => "pending", "updated_at" => finish_at(@now) }]
    run_services_for(3600 + 300)
    pings = @conn[:card_pings].where(card_id: @id, reason: "gate_red").all
    assert_equal 1, pings.size
    assert_match(/PR #112: CI stuck — jenkins\/ci pending since .* while card ##{@id} "ship" waits in Human Check/,
                 pings[0][:text])
    e = assert_raises(AgentsKanban::Invalid) { @kb.approve(@id, by: "operator") }
    assert_match(/CI stuck — jenkins\/ci pending since/, e.message)
  end

  # only the contexts the projects' ci_required lists for the repo gate; every other check is informational (named when it
  # fails); a required one that has not reported is not green; a repo the config does not list is refused, never guessed
  def test_only_required_contexts_gate
    @http.pulls = [PR]
    @port.pr_checks(@card)
    check = lambda do |statuses, runs = []|
      @http.statuses = statuses
      @http.runs = runs
      @now += 60
      @poller.run
      @port.pr_checks(@card).values_at(:state, :detail)
    end
    ok = { "state" => "success", "updated_at" => finish_at(@now) }
    red = { "state" => "failure", "updated_at" => finish_at(@now) }
    lint = { "name" => "lint", "status" => "completed", "conclusion" => "failure", "completed_at" => finish_at(@now) }
    assert_equal ["success", "passed: jenkins/ci; informational, failing: codecov, lint"],
                 check.call([ok, red.merge("context" => "codecov")], [lint])
    assert_equal ["failure", "failed: jenkins/ci"], check.call([red, ok.merge("context" => "codecov")])
    assert_equal ["nochecks", "required jenkins/ci not reported on abc; informational, failing: lint"],
                 check.call([ok.merge("context" => "codecov")], [lint])
    @http.pulls << PR.merge("number" => 1)
    @conn[:gh_pr_checks].insert(repo: "o/other", ref: "pr:1", requested_at: @now)
    @poller.run
    assert_equal "no required CI contexts for o/other: no project's .busyyaks/workflow.yml ci_required lists it",
                 @conn[:gh_pr_checks].where(repo: "o/other").get(:error)
  end

  # the handoff's ci_url must be the build of the head it hands over (a required check's target_url / details_url on
  # it): an older build or a URL naming no build is refused AT THE HANDOFF. A rebuild of the same head afterwards never
  # parks the card: the Approve asks only whether the head's required checks are green
  def test_handoff_ci_url_must_be_the_heads_build
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @port.pr_checks(@card)
    @poller.run
    hand = lambda do |url|
      @kb.handoff(@id, qa: "open the board and check the card moves", pr_url: "https://github.com/o/r/pull/112",
                       ci_url: url, ui_change: false, by: "lead")
    end
    e = assert_raises(AgentsKanban::Invalid) { hand.call("https://ci.example.com/job/r/0/") }
    assert_match(%r{ci_url https://ci.example.com/job/r/0/ is not the build of abc \(#{CI_URL}\) — hand off with the head's},
                 e.message)
    assert_equal ["doing", nil], @kb.card(@id).values_at(:column, :ci_url), "nothing written"
    hand.call(CI_URL)
    assert_equal [CI_URL, nil], [@kb.card(@id)[:ci_url], @kb.card(@id)[:approved_by]]
    rerun = "https://ci.example.com/job/r/2/"
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now), "target_url" => rerun }]
    @now += 60
    @poller.run
    assert_nil @kb.gate_hold(@kb.card(@id), @kb.board_of("o-r")), "approvable now: the head is green"
    @kb.approve(@id, by: "operator")
    assert_equal "operator", @kb.card(@id)[:approved_by]
  end

  # a handoff is taken while the head's CI still runs — the card waits in the gate held "waiting for CI", its
  # head pinned — and its ci_url is checked alike: an older build is refused at the handoff, the running build taken.
  # The Approve still waits for green.
  def test_a_handoff_on_a_running_ci_is_taken_with_the_heads_build_and_the_approve_waits
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "pending", "updated_at" => finish_at(@now) }]
    @port.pr_checks(@card)
    @poller.run
    hand = lambda do |url|
      @kb.handoff(@id, qa: "open the board and check the card moves", pr_url: "https://github.com/o/r/pull/112",
                       ci_url: url, ui_change: false, by: "lead")
    end
    e = assert_raises(AgentsKanban::Invalid) { hand.call("https://ci.example.com/job/r/0/") }
    assert_match(%r{ci_url https://ci.example.com/job/r/0/ is not the build of abc \(#{CI_URL}\)}, e.message)
    assert_equal ["doing", nil], @kb.card(@id).values_at(:column, :ci_url), "nothing written"
    hand.call(CI_URL)
    card = @kb.card(@id)
    assert_equal [CI_URL, "PR #112: CI is still running"],
                 [card[:ci_url], @kb.gate_hold(card, @kb.board_of("o-r"))]
    assert_match(/CI is still running/, assert_raises(AgentsKanban::Invalid) { @kb.approve(@id, by: "operator") }.message)
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @now += 60
    @poller.run
    @kb.approve(@id, by: "operator")
    assert_equal "operator", @kb.card(@id)[:approved_by]
  end

  # a handoff is taken while the head's CI is QUEUED (waiting for a runner), as it is while it runs: the card waits
  # in the gate held with the queued wording, the head pinned; an Approve is refused with the same words. Never "stuck".
  def test_a_handoff_on_a_queued_ci_is_taken_and_the_approve_is_refused_with_the_queued_wording
    @http.pulls = [PR]
    @http.runs = [{ "id" => 1, "status" => "queued", "started_at" => finish_at(@now - 120), "completed_at" => nil }]
    @port.pr_checks(@card)
    @poller.run
    hand_off(CI_URL)
    card = @kb.card(@id)
    words = "CI queued since #{Time.at(@now - 120).utc.strftime('%H:%M')} UTC · PR #112"
    assert_equal [CI_URL, words, "abc"], [card[:ci_url], @kb.gate_hold(card, @kb.board_of("o-r")), card[:gate_head]]
    e = assert_raises(AgentsKanban::Invalid) { @kb.approve(@id, by: "operator") }
    assert_includes e.message, words
    @http.runs = [{ "id" => 1, "status" => "completed", "conclusion" => "success", "started_at" => finish_at(@now),
                    "completed_at" => finish_at(@now), }]
    @now += 60
    @poller.run
    @kb.approve(@id, by: "operator")
    assert_equal "operator", @kb.card(@id)[:approved_by]
  end

  # Local: Deploy check: the handoff's ci_url is the build of the merge commit on the working branch (jenkins/ci on
  # local, e.g. .../job/local/23/) — or, when Jenkins coalesced it, of the branch head that contains it
  def test_a_deploy_check_handoff_passes_with_the_merge_commits_build
    card, _first, deploy = local_steps
    build = "https://jenkins.example.com/job/busyyaks/job/local/23/"
    @http.pulls = [MERGED]
    @http.statuses_by_sha["m1" * 20] = [{ "state" => "success", "updated_at" => finish_at(@now), "target_url" => build }]
    2.times do # the local PR's state, then its merge commit's CI
      @port.approval_checks(card, deploy)
      @poller.run
    end
    handing = ->(url) { @port.approval_checks(card.merge(handoff_ci_url: url), deploy) }
    assert_equal [112, "success"], handing.call(build).values_at(:number, :state)
    assert_match(%r{ci_url .*/local/22/ is not the build of the commit read \(#{build}\)},
                 handing.call(build.sub("23", "22"))[:reason])
    assert_equal "success", handing.call(nil)[:state], "no ci_url handed over: nothing to compare"

    head = "https://jenkins.example.com/job/busyyaks/job/local/24/" # coalesced: the merge commit has no checks
    @http.statuses_by_sha["m1" * 20] = []
    @http.heads["local"] = "h2" * 20
    @http.compare = "ahead"
    @http.statuses_by_sha["h2" * 20] = [{ "state" => "success", "updated_at" => finish_at(@now), "target_url" => head }]
    @now += 60
    @poller.run
    assert_equal "success", handing.call(head)[:state]
    assert_equal "success", @port.approval_checks(card, deploy)[:state], "the Approve: the head's CI, any build"
  end

  # (was: queued stuck from its suite). A queued check run has no started_at (and no check run has a created_at):
  # it is QUEUED since the later of its check suite's created_at and the first poll that saw THIS run (by id) — a re-run
  # reuses the old suite, so one queued hours after the push is queued since it appeared. Queue time never makes it stuck;
  # once it runs, the stuck clock counts from its start.
  def test_a_queued_check_run_without_a_start_is_queued_since_its_suite_and_never_stuck
    @http.pulls = [PR]
    @http.suites[77] = { "id" => 77, "created_at" => finish_at(@now - (5 * 3600)) } # the push, 5 h ago
    @http.runs = queued_run(501) # a re-run, queued now in the old suite
    seen = @now
    poll_pr(0)
    got = poll_pr(0)
    assert_equal ["pending", true], got.values_at(:state, :queued), "queued, told to the engine as pending"
    assert_equal "queued since #{finish_at(seen)}: jenkins/ci", @conn[:gh_pr_checks].get(:detail), "the suite is 5 h old"
    assert(@http.requests.any? { |u| u.end_with?("/repos/o/r/check-suites/77") })
    179.times { poll_pr(60) } # 3 h queued, polled every minute
    got = poll_pr(0)
    assert_equal ["queued", nil], [@conn[:gh_pr_checks].get(:state), got[:finished_at]], "3 h queued is not stuck"
    @http.runs = queued_run(502) # re-run again: a new run id, queued since it was first seen
    poll_pr(60)
    assert_equal "queued since #{finish_at(@now)}: jenkins/ci", @conn[:gh_pr_checks].get(:detail)
  end

  # once it runs, the stuck clock counts from its start, not from the queue; a suite with no time is refused
  def test_a_queued_check_run_that_starts_is_stuck_only_from_its_start
    @http.pulls = [PR]
    @http.suites[77] = { "id" => 77, "created_at" => finish_at(@now - (5 * 3600)) }
    @http.runs = queued_run(502)
    poll_pr(0)
    @http.runs = [{ "id" => 502, "status" => "in_progress", "started_at" => finish_at(@now), "completed_at" => nil,
                    "check_suite" => { "id" => 77 }, }]
    started = @now
    assert_equal "pending", poll_pr(0)[:state]
    assert_equal "running: jenkins/ci", @conn[:gh_pr_checks].get(:detail)
    58.times { poll_pr(60) }
    assert_equal "pending", poll_pr(0)[:state], "58 min after its start"
    3.times { poll_pr(60) }
    assert_equal ["stuck", started + 3600], poll_pr(0).values_at(:state, :finished_at), "61 min after its start"

    @http.suites[77] = { "id" => 77 }
    @http.runs = queued_run(503)
    e = assert_raises(CK::Unavailable) { poll_pr(60) }
    assert_match(/check suite 77 of jenkins\/ci has no created_at/, e.message)
  end

  def queued_run(id)
    [{ "id" => id, "status" => "queued", "started_at" => nil, "completed_at" => nil, "check_suite" => { "id" => 77 } }]
  end

  # `seconds` later: the watch asks, the github service polls, the gate reads
  def poll_pr(seconds)
    @now += seconds
    @port.pr_checks(@card)
    @poller.run
    @port.pr_checks(@card)
  end

  # a finished required check GitHub gives no completion time: refused on its row, never assumed
  def test_a_finished_check_without_a_completion_time_is_refused
    @http.pulls = [PR]
    @http.runs = [{ "status" => "completed", "conclusion" => "success", "started_at" => finish_at(@now),
                    "completed_at" => nil, }]
    @port.pr_checks(@card)
    @poller.run
    e = assert_raises(CK::Unavailable) { @port.pr_checks(@card) }
    assert_match(/o\/r abc: finished check jenkins\/ci has no completion time/, e.message)
  end

  # the enrolled projects' local / public repos no project's ci_required lists (shown on /github; never a boot refusal)
  def test_enrolled_repos_missing_from_ci_required_are_named
    assert_empty CK.unlisted(@conn), "o-r is not enrolled: nothing to list"
    enrol!
    assert_empty CK.unlisted(@conn), "o/r_local and o/r are listed"
    @conn[:projects].insert(slug: "x", path: "/projects/x", remote: "git@github.com:p/x_local.git", own: true,
                            commits_window: 0, mine_window: 0, dirty: 0, scanned_at: 0, local_mode: "upstream",
                            local_repo: "https://github.com/p/x_local.git", public_repo: "git@github.com:Up/X.git")
    assert_equal %w[Up/X p/x_local], CK.unlisted(@conn)
  end
end
