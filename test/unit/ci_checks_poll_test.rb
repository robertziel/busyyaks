# frozen_string_literal: true

require "test_helper"
require_relative "../support/ci_checks_case"

# Which PR is read and what its polled row answers: the assigned PR, the poll window, a stale or failed read.
class CiChecksPollTest < Minitest::Test
  include CiChecksCase

  # no PR assigned → nothing asked: neither the owner's branch nor the pr_url is read as the card's PR
  def test_no_assigned_pr_is_nothing_and_asks_nothing
    # metadata prs is kanban_pr_assign's alone: the assignment is cleared in the row
    @conn[:cards].where(id: @id).update(metadata: nil, pr_url: "https://github.com/o/r/pull/112")
    assert_nil @port.pr_checks(@kb.card(@id))
    assert_equal 0, @conn[:gh_pr_checks].count
    assign!("pr", "https://github.com/o/r/pull/112")
    assert_equal({ number: nil, state: "unpolled", finished_at: nil }, @port.pr_checks(@kb.card(@id)))
    assert_equal [%w[o/r pr:112]], @conn[:gh_pr_checks].select_map(%i[repo ref])
  end

  # a plain project's card PR is read on the repo its URL names; an assignment that is no PR URL is said
  def test_the_assigned_pr_is_read_on_its_own_repo
    @port.pr_checks(@kb.card(@id))
    @poller.run
    assert_includes @http.requests.first, "/repos/o/r/pulls/112"
    @conn[:cards].where(id: @id).update(metadata: JSON.generate("prs" => [{ "url" => "#112", "role" => "pr" }]))
    e = assert_raises(CK::Unavailable) { @port.pr_checks(@kb.card(@id)) }
    assert_equal "card ##{@id} metadata prs has an entry that is no PR URL: " \
                 "#{{ 'url' => '#112', 'role' => 'pr' }.to_s.inspect}", e.message
  end

  # on an enrolled project the idle watch follows the card's `local` PR (never its `pr` / `public`);
  # an unreadable local repo is said
  def test_the_idle_watch_follows_the_local_pr_on_an_enrolled_project
    enrol!
    assert_nil @port.pr_checks(@kb.card(@id)), "a `pr` PR is not an enrolled card's"
    assign!("public", "https://github.com/o/r/pull/5")
    assert_nil @port.pr_checks(@kb.card(@id)), "nor the public one"
    assign!("local", "https://github.com/o/r_local/pull/112")
    @port.pr_checks(@kb.card(@id))
    assert_equal [%w[o/r_local pr:112]], @conn[:gh_pr_checks].select_map(%i[repo ref])
  end

  # a ref the pollers no longer ask (the old branch lookup) is an error on its row, never a request
  def test_a_branch_ref_is_not_polled
    @conn[:gh_pr_checks].insert(repo: "o/r", ref: "branch:feat/x", requested_at: @now)
    @poller.run
    assert_match(/o\/r branch:feat\/x: not a pr:<n> \/ merge:<n> ref/, @conn[:gh_pr_checks].get(:error))
    assert_empty @http.requests
  end

  def test_success_failure_and_pending
    @http.pulls = [PR]
    @port.pr_checks(@card)
    @http.statuses = [{ "state" => "pending", "updated_at" => finish_at(@now - 50) }]
    @poller.run
    assert_equal "pending", @port.pr_checks(@card)[:state]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now - 50) }]
    @http.runs = [{ "status" => "completed", "conclusion" => "success", "completed_at" => finish_at(@now - 20) }]
    @poller.run
    assert_equal({ number: 112, state: "success", finished_at: @now - 20, head: "abc", base: "local", draft: false,
                   merge_state: "clean", auto_merge: false, builds: [CI_URL], detail: "passed: jenkins/ci", },
                 @port.pr_checks(@card))
    @http.runs = [{ "status" => "completed", "conclusion" => "failure", "completed_at" => finish_at(@now - 20) }]
    @poller.run
    assert_equal "failure", @port.pr_checks(@card)[:state]
  end

  # a push to a PR's branch can skip the workflow's jobs: that skipped run stands alone until the PR's own run reports.
  # Both stay in GitHub's list, whichever came last: filter=latest is per check suite (busyyaks 827c0a2: gates success beside
  # two later skipped ones)
  def test_a_skipped_check_run_is_not_a_green_ci
    @http.pulls = [PR]
    @port.pr_checks(@card)
    skipped = { "status" => "completed", "conclusion" => "skipped", "completed_at" => finish_at(@now - 50) }
    { [skipped] => "nochecks",
      [skipped, { "status" => "completed", "conclusion" => "success", "completed_at" => finish_at(@now - 20) }] => "success",
      [skipped, { "status" => "completed", "conclusion" => "failure", "completed_at" => finish_at(@now - 20) }] => "failure",
      [{ "status" => "completed", "conclusion" => "success", "completed_at" => finish_at(@now - 80) }, skipped] => "success",
    }.each do |runs, want|
      @http.runs = runs
      @poller.run
      assert_equal want, @port.pr_checks(@card)[:state], runs.inspect
    end
  end

  # a request the github service stopped polling (older than wanted_for) is asked afresh — not
  # reported as "service stopped"; inside the window an old answer still is.
  def test_a_request_outside_the_poll_window_is_asked_again
    card = @card
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    @port.pr_checks(card)
    @poller.run
    @now += 601
    assert_equal "unpolled", @port.pr_checks(card)[:state]
    @poller.run
    assert_equal "success", @port.pr_checks(card)[:state]
    @now += 181
    assert_raises(CK::Unavailable) { @port.pr_checks(card) }
  end

  # the CI poller's cache key names its KEEP set too: an entry written with another set is another key, never read
  def test_the_ci_cache_key_names_its_field_set
    url = "/repos/o/r/pulls/112"
    key = CK::Poller.cache_key(url)
    assert key.start_with?("ci:") && key.end_with?(":#{url}")
    refute_equal key, Busyyaks::GithubNetwork.cache_key("ci:", CK::Poller::KEEP - ["merged_at"], url)
    refute_equal key, "ci:#{url}", "the key before field sets were named"
  end

  def test_failed_poll_and_stale_answers_are_unavailable_not_guessed
    @port.pr_checks(@card)
    @poller.run
    @now += 181
    assert_raises(CK::Unavailable) { @port.pr_checks(@card) } # the github service stopped answering
    @http.define_singleton_method(:get) { |*| [401, {}, '{"message":"Bad credentials"}'] }
    assert_raises(CK::Unavailable) { @port.pr_checks(@card) } # re-requests (touches requested_at) while still stale
    @poller.run
    e = assert_raises(CK::Unavailable) { @port.pr_checks(@card) }
    assert_match(/rejected the token/, e.message)
  end

  def test_requested_but_never_polled_for_too_long_is_unavailable
    @port.pr_checks(@card)
    @now += 181
    assert_raises(CK::Unavailable) { @port.pr_checks(@card) }
  end

  def test_end_to_end_green_pings_the_owner_once_through_the_notifier
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now + 100) }]
    log = StringIO.new
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: log)
    n.watch # asks
    @poller.run
    @now += 100 + 600
    n.watch # nobody asked for 700 s > wanted_for: the poller rightly stopped; asked afresh, not "github stopped"
    refute_match(/idle watch skipped/, log.string)
    @poller.run
    n.watch
    n.deliver
    assert_equal 1, @launcher.sent.size, log.string
    assert_match(/CI on PR #112 finished \(success\) — hand off or fix/, @launcher.sent.first[1])
    @now += 30
    @poller.run
    n.watch
    n.deliver
    assert_equal 1, @launcher.sent.size, "one ping per CI completion"
  end

  def test_the_board_config_is_wired
    assert_equal({ ci_ping_after_minutes: 10, ci_comment_after_minutes: 20, owner_idle_hours: 4 },
                 Busyyaks::Kanban.config.idle_watch.to_h)
  end
end
