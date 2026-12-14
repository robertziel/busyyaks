# frozen_string_literal: true

require "test_helper"
require_relative "../support/ci_checks_case"
require_relative "../support/fake_gitea"

# A Gitea PR row is polled through the Gitea client and a GitHub row through GitHub's, in the same tick, each by
# the poller of its host; the CI gate reads a Gitea jenkins/ci status; a GitHub rate limit never pauses Gitea.
class GiteaPollingTest < Minitest::Test
  include CiChecksCase

  HOST = "gitea.example.test"
  REPO = "#{HOST}/acme/w".freeze
  SHA = "a1" * 20
  PS = Busyyaks::PrStates

  def ci_settings = Busyyaks::CiSettings.parse!("max_pending_minutes" => 60)
  # jenkins/ci gates on the Gitea repo too — and on a GitHub repo of the SAME owner/name (acme/w); the board of acme-w
  # names them
  def ci_required(checks = ["jenkins/ci"]) = { "acme/w" => checks, REPO => checks }

  def setup
    super
    @conn[:git_host_connections].insert(provider: "gitea", login: "bot", base_url: "https://#{HOST}", token_hint: "…t",
                                        author: "t", created_at: 0)
    @conn[:projects].insert(slug: "acme-w", path: "/projects/w", remote: "https://#{HOST}/acme/w.git",
                            pr_remote: "https://#{HOST}/acme/w.git", own: true, commits_window: 0, mine_window: 0, dirty: 0,
                            scanned_at: 0)
    @gitea = FakeGitea.new
    @gclient = Busyyaks::GiteaClient.new(token: "t", base_url: FakeGitea::BASE, http: @gitea)
    @ggate = Busyyaks::GithubPollers.new(db: @conn, host: HOST, clock: -> { @now })
    @gci = CK::Poller.new(db: @conn, client: @gclient, gate: @ggate, wanted_for: 600, ci: ci_settings, host: HOST, clock: -> {
      @now })
    @gstates = PS::Poller.new(db: @conn, client: @gclient, gate: @ggate, wanted_for: 600, host: HOST, clock: -> { @now })
    GreenCi.on!(@kb, "acme-w", ci: ci_required)
    @gid = @kb.create(slug: "acme-w", title: "gitea card", by: "lead", column: "doing")
    @kb.update(@gid, { "assignee" => "lead" }, by: "lead")
    @kb.set_owner(@gid, session: "shop", by: "lead")
    @kb.assign_pr(@gid, url: "https://#{HOST}/acme/w/pulls/7", role: "pr", by: "lead")
    @gcard = @kb.card(@gid)
  end

  def gitea_pr(**more)
    { "number" => 7, "title" => "t", "state" => "open", "merged" => false, "merged_at" => nil, "closed_at" => nil,
      "draft" => false, "mergeable" => true, "html_url" => "https://#{HOST}/acme/w/pulls/7",
      "head" => { "ref" => "feat", "sha" => SHA },
      "base" => { "ref" => "main", "sha" => "b2" * 20 }, }.merge(more.transform_keys(&:to_s))
  end

  def gitea_status(state = "success", context: "jenkins/ci")
    [{ "context" => context, "status" => state, "created_at" => finish_at(@now - 50), "updated_at" => finish_at(@now - 40),
       "target_url" => CI_URL, }]
  end

  def serve_gitea(pr: gitea_pr, statuses: gitea_status)
    @gitea.set("/repos/acme/w/pulls/7", pr)
    @gitea.set_statuses("/repos/acme/w/commits/#{SHA}/status", statuses)
  end

  def test_each_row_is_polled_by_its_host_in_one_tick_and_the_ci_gate_reads_a_gitea_status
    @port.approval_checks(@card, LOCAL_STEP)
    assert_equal "unpolled", @port.approval_checks(@gcard, LOCAL_STEP)[:state]
    assert_equal [["o/r", "pr:112"], [REPO, "pr:7"]], @conn[:gh_pr_checks].order(:id).select_map(%i[repo ref])
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now - 5) }]
    serve_gitea
    assert_equal 1, @poller.run, "GitHub's poller reads the GitHub row only"
    assert_equal ["unpolled"], [@port.approval_checks(@gcard, LOCAL_STEP)[:state]], "the Gitea row is still waiting"
    assert_equal 1, @gci.run, "Gitea's poller reads the Gitea row only"
    assert_empty @gitea.paths.grep(%r{/pulls/112}), "no GitHub row went to Gitea"
    assert_empty @http.requests.grep(/gitea|acme/), "no Gitea row went to GitHub"
    [@card, @gcard].each do |card|
      answer = @port.approval_checks(card, LOCAL_STEP)
      assert_equal ["success", "passed: jenkins/ci", [CI_URL]], [answer[:state], answer[:detail], answer[:builds]],
card[:project_slug]
    end
    assert_equal SHA, @port.approval_checks(@gcard, LOCAL_STEP)[:head]
    assert_empty @gitea.paths.grep(/check-runs/), "Gitea has no check runs: none is asked"
  end

  def test_a_gitea_repo_and_a_github_repo_of_one_name_do_not_share_an_answer_or_a_cache_entry
    @conn[:gh_pr_checks].insert(repo: "acme/w", ref: "pr:7", requested_at: @now)
    @conn[:gh_pr_checks].insert(repo: REPO, ref: "pr:7", requested_at: @now)
    @http.pulls = [PR.merge("number" => 7, "head" => { "sha" => "gh777" })]
    @http.statuses_by_sha = { "gh777" => [{ "state" => "failure", "updated_at" => finish_at(@now - 5) }] }
    serve_gitea
    @poller.run
    @gci.run
    rows = @conn[:gh_pr_checks].where(ref: "pr:7").to_h { [_1[:repo], _1.values_at(:head, :state)] }
    assert_equal({ "acme/w" => %w[gh777 failure], REPO => [SHA, "success"] }, rows)
    url = "/repos/acme/w/pulls/7"
    refute_equal CK::Poller.cache_key(url), CK::Poller.cache_key(url, host: HOST)
    refute_equal PS::Poller.cache_key(url), PS::Poller.cache_key(url, host: HOST)
    assert_equal 2, @conn[:gh_pages].where(Sequel.like(:url, "ci:%")).where(Sequel.like(:url, "%/repos/acme/w/pulls/7")).count
  end

  def test_a_gitea_repo_missing_from_ci_required_is_refused
    GreenCi.on!(@kb, "acme-w", ci: { "acme/w" => ["jenkins/ci"] }) # the Gitea repo is no longer listed
    # refused at once (the request is still registered); the poller then stores the same text on the row
    e = assert_raises(CK::Unavailable) { @port.approval_checks(@gcard, LOCAL_STEP) }
    serve_gitea
    @gci.run
    refused = %r{no required CI contexts for #{Regexp.escape(REPO)}: no project's .busyyaks/workflow.yml ci_required lists}
    assert_match(refused, @conn[:gh_pr_checks].where(repo: REPO).get(:error))
    assert_match(refused, e.message)
  end

  # Gitea Actions' target_url is a path: the board's builds must hold an absolute URL, or a handoff never matches it
  def test_a_gitea_actions_relative_target_url_reaches_the_boards_builds_as_an_absolute_url
    @port.approval_checks(@gcard, LOCAL_STEP)
    status = gitea_status("success")
    status.first["target_url"] = "/acme/w/actions/runs/360/jobs/2632"
    serve_gitea(statuses: status)
    @gci.run
    answer = @port.approval_checks(@gcard, LOCAL_STEP)
    origin = FakeGitea::BASE.sub(%r{\A(https?://[^/]+).*}, '\1')

    assert_equal ["#{origin}/acme/w/actions/runs/360/jobs/2632"], answer[:builds]
  end

  # Gitea's `warning` is not green; it does not raise and wedge the poll — only a value nobody knows does
  def test_a_gitea_warning_is_a_failure
    @port.approval_checks(@gcard, LOCAL_STEP)
    serve_gitea(statuses: gitea_status("warning"))
    @gci.run
    assert_equal ["failure", "failed: jenkins/ci"], @port.approval_checks(@gcard, LOCAL_STEP).values_at(:state, :detail)
  end

  # 2026-12-13, a real pull request: what stood on the pushed head for as long as its gates waited for a runner. The
  # push run skips every job, its `ci` included; the PR run posts `ci` only once its gates are done.
  PUSHED = [
    ["ci / config (push)", "skipped", 786, 4118], ["ci / config (pull_request)", "pending", 787, 4124],
    ["ci / gates (push)", "skipped", 786, 4119], ["ci / install (push)", "skipped", 786, 4120],
    ["ci / audit (push)", "skipped", 786, 4121], ["ci / alert (push)", "skipped", 786, 4122],
    ["ci / ci (push)", "skipped", 786, 4123], ["ci / config (pull_request)", "success", 787, 4124],
    *%w[audit binary distros flake frontend host lint ruby ruby-pg secrets].each_with_index.map { |stage, i|
      ["ci / gates (#{stage}) (pull_request)", "pending", 787, 4125 + i]
    },
    ["ci / audit (pull_request)", "skipped", 787, 4140], ["ci / alert (pull_request)", "skipped", 787, 4141],
  ].freeze

  def test_a_skipped_push_run_is_not_a_green_ci_while_the_pull_requests_run_is_unfinished
    GreenCi.on!(@kb, "acme-w", ci: { REPO => ["ci / ci"] })
    @port.approval_checks(@gcard, LOCAL_STEP)
    list = PUSHED.map { |context, state, run, job| actions_status(context, state, run, job) }
    read = lambda { |*more|
      serve_gitea(statuses: list + more.map { actions_status("ci / ci (pull_request)", _1, 787, 4150) },
                  pr: gitea_pr("title" => more.join(" ")))
      @gci.run
      @port.approval_checks(@gcard, LOCAL_STEP).values_at(:state, :detail)
    }

    # the gates are unfinished (no description says they wait: running), so `ci` is not "not reported" but not
    # finished yet — never nochecks while the commit has a run in flight
    # (changed on purpose: this was `nochecks`) and the skipped push run is never success, whatever else is read
    assert_equal ["pending", "running: #{GATES.join(', ')}"], read.()
    assert_equal ["pending", "running: ci / ci"], read.("pending")
    assert_equal ["success", "passed: ci / ci"], read.("pending", "success")
    assert_equal ["failure", "failed: ci / ci"], read.("pending", "failure")
    refute_equal "success", read.("pending").first, "the push run's skipped ci is no green"
  end

  # the same commit with Gitea saying the gates WAIT for a runner: queued (never nochecks, never success), the
  # Approve refused as for any non-green answer; the skipped push run alone, nothing unfinished, is still not reported
  def test_a_skipped_push_run_beside_gates_waiting_for_a_runner_is_queued_and_alone_it_is_not_reported
    GreenCi.on!(@kb, "acme-w", ci: { REPO => ["ci / ci"] })
    @port.approval_checks(@gcard, LOCAL_STEP)
    waiting = PUSHED.map do |context, state, run, job|
      actions_status(context, state, run, job, description: state == "pending" ? QUEUED : nil)
    end
    serve_gitea(statuses: waiting, pr: gitea_pr("title" => "waiting"))
    @gci.run
    answer = @port.approval_checks(@gcard, LOCAL_STEP)
    assert_equal ["pending", true], answer.values_at(:state, :queued), "the engine refuses an Approve on it, takes a handoff"
    assert_match(/\ACI queued since .* UTC · PR #7\z/, answer[:reason])
    assert_equal "queued", @conn[:gh_pr_checks].where(repo: REPO).get(:state)

    alone = PUSHED.reject { |_, state, *| state == "pending" }.map { |c, st, run, job| actions_status(c, st, run, job) }
    serve_gitea(statuses: alone, pr: gitea_pr("title" => "alone"))
    @gci.run
    assert_equal ["nochecks", "required ci / ci not reported on #{SHA[0, 7]}"],
                 @port.approval_checks(@gcard, LOCAL_STEP).values_at(:state, :detail)
  end

  GATES = %w[audit binary distros flake frontend host lint ruby ruby-pg secrets].map { "ci / gates (#{_1})" }.freeze

  def actions_status(context, state, run, job, description: nil, ago: 50)
    description ||= RUNNING if state == "pending" # Gitea's text for a started job; a test that means another says so
    at = finish_at(@now - ago)
    { "context" => context, "status" => state, "created_at" => at, "updated_at" => at, "description" => description,
      "target_url" => "/acme/w/actions/runs/#{run}/jobs/#{job}", }
  end

  # Gitea Actions' own texts (services/actions/commit_status.go) for a job that waits / runs
  QUEUED = "Waiting to run"
  NEEDS = "Waiting for needed jobs"
  RUNNING = "In progress"

  # `ci / ci` is the only required check; `jobs` = [[job, status, description, seconds ago]] of the PR run's other jobs
  # (`ci / ci` itself among them when it was posted). → [state, detail] as the gate reads the row.
  def read_ci(*jobs, required: ["ci / ci"])
    a_second_earlier { GreenCi.on!(@kb, "acme-w", ci: { REPO => required }) }
    @port.approval_checks(@gcard, LOCAL_STEP)
    list = jobs.each_with_index.map do |(name, state, description, ago), i|
      context = name.include?(" / ") ? "#{name} (pull_request)" : name
      actions_status(context, state, 787, 4100 + i, description: description, ago: ago || 50)
    end
    serve_gitea(statuses: list, pr: gitea_pr("title" => jobs.inspect))
    @gci.run
    [@conn[:gh_pr_checks].where(repo: REPO).get(:state), @conn[:gh_pr_checks].where(repo: REPO).get(:detail)]
  end

  def test_a_required_job_waiting_for_a_runner_is_queued_since_it_was_posted_never_running_or_stuck
    state, detail = read_ci(["ci / ci", "pending", NEEDS, 3 * 3600], ["ci / gates (ruby)", "pending", QUEUED, 3 * 3600 + 5])
    assert_equal "queued", state, "3 h queued: not stuck, queue time never counts"
    since = Time.at(@now - (3 * 3600) - 5).utc.iso8601
    assert_equal "queued since #{since}: ci / ci, ci / gates (ruby)", detail
    answer = @port.approval_checks(@gcard, LOCAL_STEP)
    words = "CI queued since #{Time.at(@now - (3 * 3600) - 5).utc.strftime('%H:%M')} UTC · PR #7"
    assert_equal ["pending", true, words],
                 answer.values_at(:state, :queued, :reason), "the engine sees a pending CI with the host's reason"
    assert_equal SHA, answer[:head]
    read_ci(["ci / ci", "pending", NEEDS, 30 * 3600])
    assert_match(/\ACI queued since 01-1\d \d\d:\d\d UTC · PR #7\z/,
                 @port.approval_checks(@gcard, LOCAL_STEP)[:reason], "queued on another day: its date is said, no year")
  end

  # the queued hold text is short — state first, PR last; the day only when not today, the year only when it differs
  def test_the_queued_reason_is_short_and_names_the_day_and_year_only_when_they_differ
    at = Time.at(@now).utc
    today = at.strftime("queued since %Y-%m-%dT%H:%M:%SZ: ci / ci")
    words = ->(detail) { @port.__send__(:queued_words, detail, 7) }
    assert_equal "CI queued since #{at.strftime('%H:%M')} UTC · PR #7", words.(today)
    yesterday = (at - 86_400).strftime("queued since %Y-%m-%dT%H:%M:%SZ: ci / ci")
    assert_equal "CI queued since #{(at - 86_400).strftime('%m-%d %H:%M')} UTC · PR #7", words.(yesterday) if at.yday > 1
    assert_equal "CI queued since 1969-12-31 23:00 UTC · PR #7", words.("queued since 1969-12-31T23:00:00Z: ci / ci")
    assert_equal "CI queued · PR #7", words.("queued: ci / ci")
  end

  # the 595363c case: Gitea posts nothing for `ci` while it waits for its `needs`; the commit has the gates pending only
  def test_a_required_job_not_reported_while_the_commits_other_jobs_wait_is_queued_not_nochecks
    state, detail = read_ci(["ci / gates (ruby)", "pending", QUEUED, 120], ["ci / gates (lint)", "pending", QUEUED, 100])
    assert_equal "queued", state
    assert_match(/\Aqueued since .+: ci \/ gates \(ruby\), ci \/ gates \(lint\), ci \/ ci\z/, detail)
    assert_equal "pending", @port.approval_checks(@gcard, LOCAL_STEP)[:state]
  end

  def test_one_running_job_makes_the_required_one_waiting_behind_it_pending
    assert_equal ["pending", "running: ci / gates (lint)"],
                 read_ci(["ci / gates (lint)", "pending", RUNNING, 100], ["ci / gates (ruby)", "pending", QUEUED, 100])
    assert_equal ["pending", "running: ci / ci"], read_ci(["ci / ci", "pending", RUNNING, 100])
    assert_equal ["pending", "running: ci / ci"],
                 read_ci(["ci / ci", "pending", RUNNING, 100], ["ci / gates (ruby)", "pending", QUEUED, 100]),
                 "the required one runs: pending, whatever else waits"
  end

  # the gate says an unknown state text too, not only "CI is still running"; a job Gitea says runs has no reason
  def test_the_gates_reason_says_a_state_text_gitea_never_writes
    read_ci(["ci / ci", "pending", "Something new", 100])
    answer = @port.approval_checks(@gcard, LOCAL_STEP)
    assert_equal ["pending", "PR #7: running: ci / ci; ci / ci: state text not recognised: \"Something new\""],
                 answer.values_at(:state, :reason)
    read_ci(["ci / ci", "pending", RUNNING, 100])
    answer = @port.approval_checks(@gcard, LOCAL_STEP)
    assert_equal ["pending", nil], answer.values_at(:state, :reason)
  end

  # a pending Actions status with a text Gitea never writes is unfinished (never green, never queued) and the row
  # says so, naming the context and the text (cut to 80); Gitea's running texts and any other CI carry no such note
  def test_a_description_gitea_does_not_say_is_unfinished_and_said_and_another_ci_is_running
    assert_equal ["pending", "running: ci / ci; ci / ci: state text not recognised: \"Something new\""],
                 read_ci(["ci / ci", "pending", "Something new", 100])
    assert_equal ["pending", "running: ci / ci; ci / ci: state text not recognised: \"\""],
                 read_ci(["ci / ci", "pending", "", 100])
    long = "x" * 100
    assert_equal ["pending", "running: ci / ci; ci / ci: state text not recognised: #{('x' * 80).inspect}"],
                 read_ci(["ci / ci", "pending", long, 100])
    ["In progress", "Canceling"].each do |text|
      assert_equal ["pending", "running: ci / ci"], read_ci(["ci / ci", "pending", text, 100]), text
    end
    assert_equal ["pending", "running: jenkins/ci"],
                 read_ci(["jenkins/ci", "pending", "Something new", 100], required: ["jenkins/ci"])
    assert_equal ["pending", "running: jenkins/ci"],
                 read_ci(["jenkins/ci", "pending", QUEUED, 100], required: ["jenkins/ci"])
  end

  def test_not_reported_with_nothing_unfinished_on_the_commit_is_nochecks
    assert_equal ["nochecks", "required ci / ci not reported on #{SHA[0, 7]}"],
                 read_ci(["ci / gates (ruby)", "success", "Successful in 3m", 100])
    serve_gitea(statuses: [actions_status("ci / ci (push)", "skipped", 786, 4090)], pr: gitea_pr("title" => "skipped only"))
    @gci.run
    assert_equal "nochecks", @conn[:gh_pr_checks].where(repo: REPO).get(:state), "a skipped required job says nothing"
  end

  def test_a_running_job_over_the_limit_is_stuck_and_queue_time_never_counts
    over = (61 * 60)
    state, detail = read_ci(["ci / ci", "pending", RUNNING, over])
    assert_equal ["stuck", true], [state, detail.start_with?("ci / ci pending since")]
    # a running sibling of the SAME workflow over the limit, the required one waiting / not reported: stuck
    assert_equal "stuck", read_ci(["ci / gates (ruby)", "pending", RUNNING, over], ["ci / ci", "pending", NEEDS, 100]).first
    assert_equal "stuck", read_ci(["ci / gates (ruby)", "pending", RUNNING, over]).first
    # a running job of ANOTHER workflow does not make it stuck, nor pending: the required one still waits
    other = ["deploy / push (x)", "pending", RUNNING, over]
    assert_equal "queued", read_ci(other, ["ci / ci", "pending", NEEDS, over * 3]).first
    # not reported, and only an unrelated workflow's job runs / waits: that job says nothing about `ci / ci`
    assert_equal "nochecks", read_ci(["deploy / push (x)", "pending", RUNNING, over]).first
    assert_equal "nochecks", read_ci(["deploy / push (x)", "pending", QUEUED, 100]).first
    # a context with no workflow prefix: any unfinished check on the commit counts
    assert_equal "queued", read_ci(["ci / gates (ruby)", "pending", QUEUED, 100], required: ["jenkins/ci"]).first
    # a queued one for 3 h beside a recently started sibling: pending (its sibling runs), not stuck
    sibling = ["ci / gates (ruby)", "pending", RUNNING, 60]
    assert_equal "pending", read_ci(sibling, ["ci / ci", "pending", NEEDS, 3 * 3600]).first
  end

  def test_a_failed_or_green_required_job_is_never_read_as_queued_or_pending_beside_waiting_ones
    waiting = ["ci / gates (ruby)", "pending", QUEUED, 100]
    assert_equal ["failure", "failed: ci / ci"], read_ci(["ci / ci", "failure", "Failing after 1m", 100], waiting)
    assert_equal ["success", "passed: ci / ci"], read_ci(["ci / ci", "success", "Successful in 1m", 100], waiting)
  end

  def test_the_builds_of_a_required_job_not_reported_yet_are_its_workflows_unfinished_jobs
    read_ci(["ci / gates (ruby)", "pending", QUEUED, 100], ["deploy / push (x)", "pending", RUNNING, 100])
    builds = @port.approval_checks(@gcard, LOCAL_STEP)[:builds]
    origin = FakeGitea::BASE
    assert_equal ["#{origin}/acme/w/actions/runs/787/jobs/4100"], builds, "the ci workflow's, not deploy's"
  end

  # Gitea Actions posts `<workflow> / <job> (<event>)`; ci_required names `ci / ci` and holds for the PR head
  # (pull_request) and for a merge commit (push); with both on one sha the newest event decides
  def test_a_required_gitea_actions_context_holds_for_either_event_and_the_newest_decides
    GreenCi.on!(@kb, "acme-w", ci: { REPO => ["ci / ci"] })
    poller = @gci
    @port.approval_checks(@gcard, LOCAL_STEP)
    status = lambda { |event, state, ago|
      { "context" => "ci / ci (#{event})", "status" => state, "created_at" => finish_at(@now - ago),
        "updated_at" => finish_at(@now - ago), "target_url" => CI_URL, }
    }
    [
      [[status.("pull_request", "success", 50)], ["success", "passed: ci / ci"]],
      [[status.("push", "success", 50)], ["success", "passed: ci / ci"]],
      [[status.("pull_request", "failure", 90), status.("push", "success", 50)], ["success", "passed: ci / ci"]],
      [[status.("pull_request", "success", 90), status.("push", "failure", 50)], ["failure", "failed: ci / ci"]],
    ].each_with_index do |(statuses, want), i|
      serve_gitea(statuses: statuses, pr: gitea_pr("title" => "round #{i}"))
      poller.run

      assert_equal want, @port.approval_checks(@gcard, LOCAL_STEP).values_at(:state, :detail), statuses.inspect
    end
  end

  def test_a_failing_gitea_status_and_an_unmapped_one
    @port.approval_checks(@gcard, LOCAL_STEP)
    serve_gitea(statuses: gitea_status("failure"))
    @gci.run
    assert_equal ["failure", "failed: jenkins/ci"], @port.approval_checks(@gcard, LOCAL_STEP).values_at(:state, :detail)
    serve_gitea(statuses: gitea_status("surprise"))
    @gitea.set("/repos/acme/w/pulls/7", gitea_pr("head" => { "sha" => SHA, "ref" => "f" }, "title" => "again"))
    @gci.run
    e = assert_raises(CK::Unavailable) { @port.approval_checks(@gcard, LOCAL_STEP) }
    assert_match(/status jenkins\/ci is "surprise"/, e.message)
  end

  def test_a_github_rate_limit_pauses_only_github
    @port.approval_checks(@card, LOCAL_STEP)
    @port.approval_checks(@gcard, LOCAL_STEP)
    serve_gitea
    @gate.rate_limited!(Busyyaks::GithubNetwork::RateLimited.new("limit", reset: @now + 900))
    refute_nil @gate.paused
    assert_nil @ggate.paused, "Gitea's gate is its own"
    assert_equal %w[pr_pollers pr_pollers:gitea.example.test], [Busyyaks::GithubPollers.name_for(nil), Busyyaks::GithubPollers.name_for(HOST)]
    assert_equal 0, @poller.run, "GitHub: paused, nothing sent"
    assert_empty @http.requests
    assert_equal 1, @gci.run, "Gitea: still polled"
    assert_equal "success", @port.approval_checks(@gcard, LOCAL_STEP)[:state]
    @ggate.finished(@gclient)
    assert_equal [["pr_pollers", true], ["pr_pollers:#{HOST}", false]],
                 @conn[:gh_pollers].order(:name).select_map(%i[name paused_until]).map { |n, until_| [n, !until_.nil?] },
                 "one gh_pollers row per host: GitHub's paused, Gitea's not"
  end

  def test_pr_states_of_a_gitea_pr_open_merged_closed_with_its_reason
    reader = PS::Reader.new(db: @conn, stale_after: 180, wanted_for: 600, clock: -> { @now })
    assert_equal({ state: "checking" }, reader.lookup(REPO, "pr:7"))
    assert_equal({ state: "checking" }, reader.lookup("o/r", "pr:112"))
    serve_gitea
    assert_equal 1, @gstates.run, "Gitea's states poller reads the Gitea row only"
    open = PS::Reader.new(db: @conn, stale_after: 180, wanted_for: 600, clock: -> { @now }).lookup(REPO, "pr:7")
    assert_equal ["open", 7, "main", "clean", false, SHA, "t"],
open.values_at(:state, :number, :base, :merge_state, :auto_merge, :head, :title)
    assert_equal({ state: "checking" }, reader.lookup("o/r", "pr:112"), "the GitHub row was not polled by it")
    @now += 60
    @gitea.set("/repos/acme/w/pulls/7", gitea_pr("state" => "closed", "closed_at" => "2026-12-02T10:00:00Z"))
    @gitea.set_list("/repos/acme/w/issues/7/timeline",
                    [{ "type" => "close", "created_at" => "2026-12-02T10:00:00Z", "user" => { "login" => "robert" } }])
    @gstates.run
    closed = PS::Reader.new(db: @conn, stale_after: 180, wanted_for: 600, clock: -> { @now }).lookup(REPO, "pr:7")
    assert_equal ["closed", "by robert"], closed.values_at(:state, :reason)
    @now += 60
    @gitea.set("/repos/acme/w/pulls/7", gitea_pr("state" => "closed", "merged" => true, "merged_at" => "2026-12-03T10:00:00Z",
                                                  "closed_at" => "2026-12-03T10:00:00Z"))
    @gstates.run
    assert_equal "merged", PS::Reader.new(db: @conn, stale_after: 180, wanted_for: 600, clock: -> {
      @now }).lookup(REPO, "pr:7")[:state]
  end

  def test_a_pr_on_a_host_that_is_not_connected_says_so_and_asks_nothing
    @conn[:git_host_connections].where(provider: "gitea").delete
    reader = PS::Reader.new(db: @conn, stale_after: 180, wanted_for: 600, clock: -> { @now })
    assert_equal({ error: "Gitea (#{HOST}) not connected — Settings → Git hosts" }, reader.lookup(REPO, "pr:7"))
    assert_equal({ error: "Gitea (#{HOST}) not connected — Settings → Git hosts" }, reader.checks(REPO, 7))
    assert_equal({ state: "checking" }, reader.lookup("o/r", "pr:112"), "GitHub is connected")
    assert_empty @conn[:gh_pr_states].where(repo: REPO).all, "nothing is asked of a host with no poller"
    answer = @port.approval_checks(@gcard, LOCAL_STEP)
    assert_equal ["blocked", "Gitea (#{HOST}) not connected — Settings → Git hosts"], answer.values_at(:state, :reason)
    assert_empty @conn[:gh_pr_checks].where(repo: REPO).all
  end

  def test_the_roles_of_a_project_on_a_connected_gitea_name_its_repo_id
    roles = Busyyaks::Kanban.pr_roles(@conn).pr_roles({ project_slug: "acme-w" })
    assert_equal({ "pr" => { repos: [REPO], required: false } }, roles)
    @conn[:git_host_connections].where(provider: "gitea").delete
    assert_match(/is not on github.com or a connected Gitea/,
Busyyaks::Kanban.pr_roles(@conn).pr_roles({ project_slug: "acme-w" })["pr"][:error])
  end
end
