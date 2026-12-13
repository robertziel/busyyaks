# frozen_string_literal: true

require "stringio"
require "uri"
require "digest"
require "busyyaks/kanban"
require "busyyaks/ci_checks"
require_relative "green_ci"

# The idle watch on busyyaks's wiring: Port (notifier side) + Poller (github side) over gh_pr_checks, into the engine's
# Notifier. A fake api.github.com and a fake launcher; the engine's own rules are tested in the vendored suite.
# What every test/unit/ci_checks_*_test.rb includes (after test_helper): the fakes, the setup, the shared steps.
module CiChecksCase
  include DBReset

  CK = Busyyaks::CiChecks

  class FakeHttp
    attr_accessor :pulls, :statuses, :runs, :requests, :statuses_by_sha, :heads, :compare, :short_by, :suites, :events
    def initialize
      @requests = []
      @pulls = []
      @statuses = []
      @runs = []
      @statuses_by_sha = {}
      @heads = {}
      @short_by = 0
      @suites = {}
    end

    # a status / run without the fields a test does not care about: the gating jenkins/ci context, posted when it
    # last changed, its build URL
    def status(s) = { "context" => "jenkins/ci", "created_at" => s["updated_at"], "target_url" => CI_URL }.merge(s)
    def run(r) = { "id" => 1, "name" => "jenkins/ci", "started_at" => r["completed_at"], "details_url" => CI_URL }.merge(r)

    # one page of a list GitHub counts (`total_count`); short_by = how many more it counts than it hands over
    def paged(url, key, all)
      q = URI.decode_www_form(URI("https://x#{url}").query.to_s).to_h
      per = Integer(q.fetch("per_page", 30))
      page = all.each_slice(per).to_a[Integer(q.fetch("page", 1)) - 1] || []
      { "total_count" => all.size + @short_by, key => page }
    end

    def get(url, headers)
      raise "no token" unless headers["Authorization"]
      @requests << url
      path = url.sub(/\?.*/, "")
      body = case path
             when %r{/pulls/(\d+)\z}
               pr = @pulls.find { |p| p["number"] == Regexp.last_match(1).to_i }
               # a closed PR has its closed_at (the PR watch tells each close once, keyed by it)
               pr && pr["state"] == "closed" ? { "closed_at" => "2026-11-16T23:06:57Z" }.merge(pr) : pr
             when %r{/issues/\d+/events}
               return [500, {}, "{\"message\":\"Server Error\"}"] if @events == :fail

               @events || [{ "event" => "closed", "actor" => { "login" => "octo" } }]
             when %r{/commits/([^/]+)/status\z}
               paged(url, "statuses", @statuses_by_sha.fetch(Regexp.last_match(1), @statuses).map { |x| status(x) })
             when %r{/branches/([^/?]+)\z}
               sha = @heads[Regexp.last_match(1)]
               sha && { "commit" => { "sha" => sha } }
             when %r{/compare/} then @compare && { "status" => @compare }
             when %r{/check-suites/(\d+)\z} then @suites[Regexp.last_match(1).to_i]
             when %r{/check-runs\z} then paged(url, "check_runs", @runs.map { |x| run(x) })
             end
      return [404, {}, "{\"message\":\"Not Found\"}"] if body.nil?

      json = JSON.generate(body)
      etag = "\"#{Digest::SHA1.hexdigest(json)}\""
      return [304, {}, ""] if headers["If-None-Match"] == etag # GitHub: unchanged since that ETag, not rate-counted

      [200, { "etag" => etag }, json]
    end
  end

  class FakeLauncher
    attr_accessor :commit
    def git(session:, socket:) = { "ok" => true, "last_commit_at" => @commit }
    def notify(session:, socket:, text:) = (sent << [session, text]; { "ok" => true })
    def sent = (@sent ||= [])
    def sessions = [{ "name" => "shop" }]
    def agents = { "age_s" => 1, "interval_s" => 5, "sessions" => [] }
    def dialog(**) = { "ok" => true, "dialog" => nil }
  end

  CI_URL = "https://ci.example.com/job/r/1/" # the build every fake check names (the handoffs below hand it over)
  # an open PR on the local repo's working branch that merges cleanly (the gate reads base, draft, mergeable)
  PR = { "number" => 112, "state" => "open", "draft" => false, "head" => { "sha" => "abc" }, "base" => { "ref" => "local" },
         "mergeable" => true, "mergeable_state" => "clean", }.freeze
  PUB = PR.merge("number" => 5, "base" => { "ref" => "main" }).freeze # the public PR, on the public repo's main

  LOCAL_STEP = { from: "human_check", to: "local_merged_pr", then: "deploy_check", name: "Approve", final: false }.freeze
  PUBLIC_STEP = { from: "public_review", to: "ready", then: "merged", name: "PR approved", final: true }.freeze

  MERGED = PR.merge("state" => "closed", "merged_at" => "2026-11-09T10:00:00Z", "merge_commit_sha" => "m1" * 20,
                    "base" => { "ref" => "local" }).freeze

  # ── the quiet-card ping on an approved card, on the real Port + Poller and the local_v4 board ──────────────
  # the approval → the column it puts the card in → the label of the agent's next step
  APPROVED = { "local_human_review" => ["local_merged_pr", "Local: Deploy check"],
               "deploy_check" => ["public_create_pr", "Public: Agent review"],
               "public_human_review" => %w[awaiting_merge Done], }.freeze
  STRETCH = 1800 # kanban.yml progress_watch.stale_minutes in the test config
  FIRST_READ = 90 # the first watch + poll after the approval: the stretch counts from the evidence read then

  def setup
    super
    @conn = Hanami.app["db.gateway"].connection
    @conn[:projects].insert(slug: "o-r", path: "/projects/r", remote: "git@github.com:o/r.git",
                            pr_remote: "git@github.com:o/r.git", own: true, commits_window: 0, mine_window: 0, dirty: 0,
                            scanned_at: 0)
    @now = 1_000_000
    @http = FakeHttp.new
    @launcher = FakeLauncher.new
    @client = client = Busyyaks::GithubNetwork::Client.new(token: "t", http: @http)
    @gate = Busyyaks::GithubPollers.new(db: @conn, clock: -> { @now })
    @poller = CK::Poller.new(db: @conn, client: client, gate: @gate, wanted_for: 600, ci: ci_settings, clock: -> { @now })
    @port = CK::Port.new(db: @conn, projects: ->(s) { @conn[:projects].where(slug: s).first },
                         approvals: ->(s) { CK.steps(@kb.board_of(s)) }, launcher: @launcher, stale_after: 180, wanted_for: 600,
                         clock: -> { @now }, sub_branch: Busyyaks::Kanban.sub_branch(@conn))
    @states = Busyyaks::PrStates::Poller.new(db: @conn, client: client, gate: @gate, wanted_for: 600, clock: -> { @now })
    @kb = Busyyaks::Kanban.store(@conn, clock: -> { @now })
    GreenCi.on!(@kb, "o-r") # every gate of the test board asks CI
    @id = @kb.create(slug: "o-r", title: "ship", by: "lead", column: "doing")
    @kb.update(@id, { "assignee" => "lead" }, by: "lead")
    @kb.set_owner(@id, session: "shop", by: "lead")
    assign!("pr", "https://github.com/o/r/pull/112") # the PR its agent opened (a test without one clears it)
    @card = @kb.card(@id)
  end

  # A board saved a second BEFORE the test's `now`: the poller's verdicts are stamped with the tick's `now`, and one read at
  # or before its repo's list last changed is read again (PrStates.judged_before?), so a board saved in the very second a
  # test reads in would never be served a verdict. The save is the setup's, not the moment under test.
  def a_second_earlier
    @now -= 1
    yield
  ensure
    @now += 1
  end

  def finish_at(t) = Time.at(t).utc.iso8601

  # config ci: a check pending over 60 min is stuck. jenkins/ci gates on the test repos: the board of o-r names
  # them (GreenCi::CI)
  def ci_settings = Busyyaks::CiSettings.parse!("max_pending_minutes" => 60)

  # a card's PRs are the ones assigned to it (kanban_pr_assign → metadata prs, a list), nothing else
  def assign!(role, url) = @kb.assign_pr(@id, url: url, role: role, by: "lead")

  # the first gate's answer for the local PR #112 as `pr` reads on GitHub (green checks)
  def local_gate(pr)
    enrol!
    assign!("local", "https://github.com/o/r_local/pull/112")
    @http.pulls = [pr]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now - 5) }]
    @port.approval_checks(@kb.card(@id), LOCAL_STEP)
    @poller.run
    @port.approval_checks(@kb.card(@id), LOCAL_STEP)
  end

  def enrol!
    @conn[:projects].where(slug: "o-r").update(local_mode: "own", local_repo: "git@github.com:o/r_local.git",
                                               public_repo: "git@github.com:o/r.git", public_head: "git@github.com:o/r.git",
                                               local_base: "local", public_base: "main")
  end

  # the local board: its first approval (Local: Human review) = the open local PR's checks; Local: Deploy check →
  # Open public PR = the local PR merged + jenkins/ci of its MERGE commit (on the working branch) green. The steps are
  # the board's own approvals (Board#approvals), not written by hand.
  def local_steps
    enrol!
    v3 = GreenCi.fixture("local_v4")
    a_second_earlier { @kb.board_save("o-r", v3, by: "operator") }
    assign!("local", "https://github.com/o/r_local/pull/112")
    steps = CK.steps(@kb.board_of("o-r"))
    assert_equal %w[local_human_review deploy_check public_human_review], steps.map { |s| s[:from] }
    [@kb.card(@id), steps[0], steps[1]]
  end

  def hand_off(ci_url)
    @kb.handoff(@id, qa: "open the board and check the card moves", pr_url: "https://github.com/o/r/pull/112",
                     ci_url: ci_url, ui_change: false, by: "lead")
  end

  # the agent's handoff on green CI: the first try asks (refused, not read yet), the github service polls, the retry
  # passes
  def handoff!
    2.times do
      return @kb.handoff(@id, qa: "open the board and check the card moves", pr_url: "https://github.com/o/r/pull/112",
                              ci_url: "https://ci.example.com/job/r/1/", ui_change: false, by: "lead")
    rescue AgentsKanban::Invalid => e
      raise unless e.message.include?("CI not read yet")

      @poller.run
    end
    flunk "handoff refused twice"
  end

  # the compose cadences: a watch pass every 30 s (notifier_watch_seconds), a poll every 60 s (github_ci_interval_seconds)
  def run_services_for(seconds)
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
    (seconds / 30).times do |i|
      @now += 30
      n.watch
      @poller.run if i.odd?
    end
  end

  # card #248 on the local_v3 board (an enrolled project): the Local: Human review gate path — handed off on green
  # CI of the LOCAL PR, approvable now (counted, a review); its CI re-runs red → held, the owner pinged once; green
  # again → counted, "ready for your approval" once
  def local_gate!
    enrol!
    v3 = GreenCi.fixture("local_v4")
    a_second_earlier { @kb.board_save("o-r", v3, by: "operator") }
    @conn[:cards].where(id: @id).update(column: "local_agent_review")
    assign!("local", "https://github.com/o/r_local/pull/112")
    @http.pulls = [PR]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    2.times do
      @kb.handoff(@id, qa: "open the board and check the card moves", pr_url: "https://github.com/o/r_local/pull/112",
                       ci_url: "https://ci.example.com/job/r/1/", ui_change: false, by: "lead")
      break
    rescue AgentsKanban::Invalid => e
      raise unless e.message.include?("CI not read yet")

      @poller.run
    end
    assert_equal %w[local_human_review abc], @kb.card(@id).values_at(:column, :gate_head)
  end

  # One card per approval gate of the local_v4 board, each with green CI as its step reads it: Local: Human review (the
  # open local PR), Local: Deploy check (the local PR merged + its merge commit's CI), Public: Human review and
  # Awaiting merge — the operator dragged that card there, unapproved: Approve approves it in place — (the
  # local PR merged + the open public PR). → {gate => card id}
  def gated_cards
    enrol!
    a_second_earlier { @kb.board_save("o-r", GreenCi.fixture("local_v4"), by: "operator") }
    merged = ->(n) { MERGED.merge("number" => n, "merge_commit_sha" => format("%040d", n)) }
    @http.pulls = [PR, merged[113], merged[114], merged[115], PUB, PUB.merge("number" => 6)]
    @http.statuses = [{ "state" => "success", "updated_at" => finish_at(@now) }]
    { "local_human_review" => [112, nil], "deploy_check" => [113, nil], "public_human_review" => [114, 5],
      "awaiting_merge" => [115, 6], }.to_h do |gate, (local, public)|
      id = @kb.create(slug: "o-r", title: gate, by: "lead", column: gate)
      @kb.assign_pr(id, url: "https://github.com/o/r_local/pull/#{local}", role: "local", by: "lead")
      @kb.assign_pr(id, url: "https://github.com/o/r/pull/#{public}", role: "public", by: "lead") if public
      [gate, id]
    end
  end

  def wait_in_the_gates(notifier, seconds)
    (seconds / 30).times do # notifier_watch_seconds = 30; the github service polls what was asked
      @now += 30
      notifier.watch
      @poller.run
    end
  end

  # A real handoff for the first gate: its merged PR is answered by the merge commit only after an approve that follows it
  def approved_card(gate)
    id = gated_cards.fetch(gate)
    @conn[:projects].where(slug: "o-r").update(scanned_at: @now, branch_tips: "{}", remote_heads: "{}")
    # the card's own session (card 612: a lead owns a card only to hand it to a worker — never its quiet-card agent)
    @kb.register_session(session: "shop", project: "o-r", type: "plain", launcher: "fullclaude", by: "lead")
    @kb.set_owner(id, session: "shop", by: "lead")
    hand_in(id) if gate == "local_human_review"
    try_read { @kb.approve(id, by: "operator") }
    assert_equal APPROVED.fetch(gate).first, @kb.card(id)[:column]
    @conn[:card_pings].delete
    id
  end

  def hand_in(id)
    @conn[:cards].where(id: id).update(column: "local_agent_review")
    try_read do
      @kb.handoff(id, qa: "Open the page and check the row", pr_url: "https://github.com/o/r_local/pull/112",
                      ci_url: CI_URL, ui_change: false, by: "lead")
    end
  end

  # the first ask of a row answers "not read yet": the github service polls it, and the second ask reads it
  def try_read
    3.times do
      return yield
    rescue AgentsKanban::Invalid => e
      raise unless e.message.include?("not read yet")

      @poller.run
    end
    flunk "never read"
  end

  def merge_the_local_pr!
    @http.pulls = @http.pulls.map { |p|
 p["number"] == 112 ? MERGED.merge("number" => 112, "merge_commit_sha" => format("%040d", 112)) : p }
  end

  def red! = @http.statuses = [{ "state" => "failure", "updated_at" => finish_at(@now) }]

  # → the owner's first quiet-card ping, after watching as the notifier and the github service do
  def quiet_ping(id, &after_poll)
    n = AgentsKanban::Notifier.new(@kb, client: @launcher, ci: @port, clock: -> { @now }, grace: 60, log: StringIO.new)
    ((STRETCH + FIRST_READ) / 30).times do
      @now += 30
      @conn[:projects].where(slug: "o-r").update(scanned_at: @now)
      n.watch
      @poller.run
      after_poll&.call
      text = @conn[:card_pings].where(card_id: id, session: "shop", reason: "progress").get(:text)
      return text if text
    end
    flunk "no quiet-card ping on card #{id} in #{STRETCH + FIRST_READ}s"
  end

  def wait_with_the_scanner(notifier, seconds)
    (seconds / 30).times do
      @now += 30
      @conn[:projects].where(slug: "o-r").update(scanned_at: @now)
      notifier.watch
      @poller.run
    end
  end
end
