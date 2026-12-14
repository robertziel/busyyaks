# frozen_string_literal: true

require "test_helper"
require "busyyaks/gitea_client"
require_relative "../support/fake_gitea"

# GiteaClient answers the pollers' GitHub-shaped paths from Gitea's API (the fake serves the field names of its
# swagger) — each mapped endpoint, a path with no mapping raising, the status states mapped explicitly.
class GiteaClientTest < Minitest::Test
  N = Busyyaks::GithubNetwork
  SHA = "a1" * 20
  BASE_SHA = "b2" * 20
  FILES_DIFF = <<~DIFF
    diff --git a/a.rb b/a.rb
    index 1..2 100644
    --- a/a.rb
    +++ b/a.rb
    @@ -1 +1 @@
    -x
    +y
    diff --git a/old.rb b/new.rb
    similarity index 100%
    rename from old.rb
    rename to new.rb
    diff --git a/gone.rb b/gone.rb
    deleted file mode 100644
    --- a/gone.rb
    +++ /dev/null
    @@ -1,2 +0,0 @@
    -a
    -b
    diff --git a/logo.png b/logo.png
    new file mode 100644
    Binary files /dev/null and b/logo.png differ
    diff --git a/z.rb b/z.rb
    new file mode 100644
    --- /dev/null
    +++ b/z.rb
    @@ -0,0 +1 @@
    +z
  DIFF


  def setup
    @gitea = FakeGitea.new
    @client = Busyyaks::GiteaClient.new(token: "t0ken", base_url: FakeGitea::BASE, http: @gitea)
  end

  def pull(**more)
    { "number" => 7, "title" => "t", "state" => "open", "merged" => false, "merged_at" => nil, "closed_at" => nil,
      "draft" => false, "mergeable" => true, "merge_commit_sha" => nil, "auto_merge" => nil, "html_url" => "https://x/7",
      "head" => { "ref" => "feat", "sha" => SHA, "label" => "feat" }, "base" => { "ref" => "main", "sha" => BASE_SHA }, }
      .merge(more.transform_keys(&:to_s))
  end

  def test_requests_carry_the_token_header_and_the_server_base
    @gitea.set("/user", { "login" => "gitea-bot" })
    assert_equal "gitea-bot", @client.get("/user").body["login"]
    assert_equal "#{FakeGitea::BASE}/api/v1/user", @gitea.requests.last.first
    assert_equal [1, 0, {}], [@client.calls, @client.not_modified, @client.rate]
    assert_raises(N::Error) { Busyyaks::GiteaClient.new(token: " ", base_url: FakeGitea::BASE, http: @gitea) }
  end

  def test_a_pull_is_answered_with_its_github_shaped_mergeability_and_an_etag_makes_a_304
    @gitea.set("/repos/acme/w/pulls/7", pull)
    page = @client.get("/repos/acme/w/pulls/7", accept: "application/vnd.github+json")
    assert_equal ["clean", SHA, BASE_SHA, "main"],
                 [page.body["mergeable_state"], page.body.dig("head", "sha"), page.body.dig("base", "sha"),
                  page.body.dig("base", "ref"),]
    { { mergeable: false } => "dirty", { mergeable: nil } => "unknown", { draft: true } => "draft" }.each do |more, state|
      @gitea.set("/repos/acme/w/pulls/8", pull(**more))
      assert_equal state, @client.get("/repos/acme/w/pulls/8").body["mergeable_state"], more.inspect
    end
    again = @client.get("/repos/acme/w/pulls/7", etag: page.etag)
    assert again.not_modified?
    assert_equal 1, @client.not_modified
    assert_equal 404, @client.get("/repos/acme/w/pulls/9", missing_ok: true).status
    assert_raises(N::Error) { @client.get("/repos/acme/w/pulls/9") }
  end

  def test_a_failed_request_is_the_tokens_or_the_servers
    @gitea.fail_with = [401, "token is required"]
    e = assert_raises(N::Rejected) { @client.get("/user") }
    assert_match(/Gitea rejected the token \(401\) at \/user: token is required/, e.message)
    @gitea.fail_with = [403, "token does not have at least one of required scope(s): read:user"]
    assert_raises(N::Rejected) { @client.get("/user") }
    @gitea.fail_with = [500, "boom"]
    e = assert_raises(N::Error) { @client.get("/user") }
    assert_match(/Gitea 500 at \/user: boom/, e.message)
    refute_kind_of N::Rejected, e
    @gitea.fail_with = [429, "slow down"]
    assert_raises(N::RateLimited) { @client.get("/user") }
  end

  # a host's error text reaches Settings and the API — cut, the JSON message included
  def test_a_reflected_error_text_is_cut_to_200_chars_json_or_not
    @gitea.fail_with = [500, "x" * 5000]
    assert_equal "Gitea 500 at /user: #{'x' * 200}", assert_raises(N::Error) { @client.get("/user") }.message
    @gitea.fail_with = nil
    @gitea.fail_raw = [502, "y" * 5000]
    assert_equal "Gitea 502 at /user: #{'y' * 200}", assert_raises(N::Error) { @client.get("/user") }.message
  end

  # a JSON body that is no object is a refusal in words, never a TypeError
  def test_a_json_body_of_the_wrong_shape_is_an_error_not_a_type_error
    %w[[] null 7 "s"].each do |raw|
      @gitea.fail_raw = [500, raw]
      assert_match(/\AGitea 500 at \/user: /, assert_raises(N::Error) { @client.get("/user") }.message, raw)
      @gitea.fail_raw = nil
      @gitea.set_raw("/user", raw)
      e = assert_raises(N::Error, raw) { @client.get("/user") }
      assert_match(%r{Gitea answered /user with \w+ JSON, not hash JSON}, e.message, raw)
    end
    @gitea.set_raw("/repos/acme/w/issues/7/timeline", "{}")
    e = assert_raises(N::Error) { @client.get("/repos/acme/w/issues/7/events?per_page=100&page=1") }
    assert_match(/not array JSON/, e.message)
  end

  # a path segment of dots walks out of the repo: never mapped, so never requested
  def test_a_repo_of_dot_only_segments_is_never_requested
    ["/repos/../../pulls/7", "/repos/./w/pulls/7", "/repos/acme/../pulls/7", "/repos/.../w/pulls/7"].each do |path|
      e = assert_raises(N::Error, path) { @client.get(path) }
      assert_match(/no mapping for/, e.message, path)
    end
    assert_empty @gitea.requests
    @gitea.set("/repos/acme/w.x/pulls/7", pull)
    assert_equal 7, @client.get("/repos/acme/w.x/pulls/7").body["number"], "a dot inside a name is a name"
  end

  def test_the_files_are_one_whole_list_on_page_one_with_each_files_patch_cut_from_the_diff
    @gitea.page_cap = 2 # the server hands out two per page: the client reads until the total
    files = [{ "filename" => "a.rb", "status" => "modified", "additions" => 1, "deletions" => 1 },
             { "filename" => "new.rb", "previous_filename" => "old.rb", "status" => "renamed", "additions" => 0,
               "deletions" => 0, },
             { "filename" => "gone.rb", "status" => "deleted", "additions" => 0, "deletions" => 2 },
             { "filename" => "logo.png", "status" => "added", "additions" => 0, "deletions" => 0 },
             { "filename" => "z.rb", "status" => "added", "additions" => 1, "deletions" => 0 },]
    @gitea.set_list("/repos/acme/w/pulls/7/files", files)
    @gitea.set_text("/repos/acme/w/pulls/7.diff", FILES_DIFF)
    got = @client.get("/repos/acme/w/pulls/7/files?per_page=100&page=1").body
    assert_equal %w[a.rb new.rb gone.rb logo.png z.rb], got.map { _1["filename"] }
    assert_equal [nil, "old.rb", nil, nil, nil], got.map { _1["previous_filename"] }
    assert_equal %w[modified renamed removed added added], got.map { _1["status"] }, "Gitea's deleted is GitHub's removed"
    assert_equal ["@@ -1 +1 @@\n-x\n+y", nil, "@@ -1,2 +0,0 @@\n-a\n-b", nil, "@@ -0,0 +1 @@\n+z"], got.map { _1["patch"] },
                 "no hunk (a rename, a binary file) = no patch"
    assert_empty @client.get("/repos/acme/w/pulls/7/files?per_page=100&page=2").body, "page 2 is empty: page 1 held them all"
    assert_equal 3, @gitea.requests.count { _1.first.include?("/files?") }, "two Gitea pages + the empty page 2 sent nothing"
  end

  # Gitea Actions posts a PATH as target_url; the board needs a URL (a handoff matches the build by it)
  def test_a_relative_target_url_becomes_a_url_on_the_gitea_origin_an_absolute_one_stays_and_junk_is_nil
    path = "/repos/acme/w/commits/#{SHA}/status"
    st = ->(url) {
      { "context" => "ci / ci (push)", "status" => "success", "created_at" => "2026-12-01T10:00:00Z",
        "updated_at" => "2026-12-01T10:05:00Z", "target_url" => url, } }
    origin = FakeGitea::BASE.sub(%r{\A(https?://[^/]+).*}, '\1')
    { "https://ci.example.test/job/1" => "https://ci.example.test/job/1",
      "" => nil, nil => nil, "javascript:alert(1)" => nil, "ftp://x/y" => nil, "//evil.example/x" => nil, }.each do |url, want|
      @gitea.set_statuses(path, [st.(url)])
      got = @client.get("#{path}?per_page=100&page=1").body["statuses"].first["target_url"]

      want ? assert_equal(want, got, url.inspect) : assert_nil(got, url.inspect)
    end
    @gitea.set_statuses(path, [st.("/acme/w/actions/runs/360/jobs/2632")])

    assert_equal "#{origin}/acme/w/actions/runs/360/jobs/2632",
                 @client.get("#{path}?per_page=100&page=1").body["statuses"].first["target_url"]
  end

  # base_url is the server URL (the client adds /api/v1); a Gitea under a sub-path already sends it in the relative target_url
  def test_a_relative_target_url_keeps_the_sub_path_gitea_put_in_it_without_doubling_it
    client = Busyyaks::GiteaClient.new(token: "t0ken", base_url: "https://h.test/git", http: @gitea)
    path = "/repos/acme/w/commits/#{SHA}/status"
    status = { "context" => "ci / ci (push)", "status" => "success", "created_at" => "2026-12-01T10:00:00Z",
               "updated_at" => "2026-12-01T10:05:00Z", "target_url" => "/git/acme/w/actions/runs/1/jobs/2", }
    @gitea.set_statuses(path, [status])

    assert_equal "https://h.test/git/acme/w/actions/runs/1/jobs/2",
                 client.get("#{path}?per_page=100&page=1").body["statuses"].first["target_url"]
    assert_includes @gitea.requests.last.first, "https://h.test/git/api/v1/", "the API stays under the sub-path"
  end

  def test_the_combined_status_is_one_whole_list_with_states_mapped_and_an_unmapped_state_raising
    @gitea.page_cap = 2
    path = "/repos/acme/w/commits/#{SHA}/status"
    st = ->(ctx, state) {
      { "context" => ctx, "status" => state, "created_at" => "2026-12-01T10:00:00Z", "updated_at" => "2026-12-01T10:05:00Z",
"target_url" => "https://ci/#{ctx}", } }
    @gitea.set_statuses(path,
[st.("a", "success"), st.("b", "pending"), st.("c", "running"), st.("d", "failure"), st.("e", "error"),
                                  st.("g", "warning"),])
    body = @client.get("#{path}?per_page=100&page=1").body
    assert_equal 6, body["total_count"]
    assert_equal %w[success pending pending failure failure failure], body["statuses"].map { _1["state"] }
    assert_equal ["a", "2026-12-01T10:00:00Z", "2026-12-01T10:05:00Z", "https://ci/a"],
                 body["statuses"].first.values_at("context", "created_at", "updated_at", "target_url")
    assert_equal({ "total_count" => 0, "statuses" => [] }, @client.get("#{path}?per_page=100&page=2").body)
    %w[surprise].each do |state|
      @gitea.set_statuses(path, [st.("a", state)])
      e = assert_raises(N::Error) { @client.get("#{path}?per_page=100&page=1") }
      assert_match(/status a is "#{state}"/, e.message)
    end
  end

  # Gitea Actions posts `<workflow> / <job> (<event>)`; one required name (`ci / ci`) holds for a PR head
  # (pull_request) and a merge commit (push), so the event is cut off
  def test_a_gitea_actions_context_loses_its_event_and_any_other_context_is_kept
    path = "/repos/acme/w/commits/#{SHA}/status"
    ctxs = ["ci / ci (push)", "ci / ci-gates (pull_request)", "ci / gates (schedule)", "jenkins/ci", "Build (v2) (x)",
            "ci / a (b) (push)", "ci / x (Push)",]
    @gitea.set_statuses(path, ctxs.each_with_index.map { |c, i| gitea_status(c, "success", i) })
    got = @client.get("#{path}?per_page=100&page=1").body["statuses"].map { _1["context"] }

    assert_equal ["ci / ci", "ci / ci-gates", "ci / gates", "jenkins/ci", "Build (v2) (x)", "ci / a (b)", "ci / x (Push)"], got
  end

  # both events on one sha (a PR head that was also pushed): ONE status per context, the newest by updated_at
  def test_when_two_events_posted_one_context_the_newest_status_wins
    path = "/repos/acme/w/commits/#{SHA}/status"
    old = gitea_status("ci / ci (pull_request)", "failure", 0, at: "2026-12-01T10:00:00Z")
    new = gitea_status("ci / ci (push)", "success", 1, at: "2026-12-01T10:30:00Z")
    other = gitea_status("ci / lint (push)", "pending", 2, at: "2026-12-01T09:00:00Z")
    [[old, new], [new, old]].each do |order|
      @gitea.set_statuses(path, [*order, other])
      body = @client.get("#{path}?per_page=100&page=1").body

      assert_equal [["ci / ci", "success"], ["ci / lint", "pending"]],
                   body["statuses"].map { _1.values_at("context", "state") }.sort
      assert_equal 2, body["total_count"]
    end
  end

  # a job SKIPPED for one event (the `push` run of a PR-only job) must never hide another event's result
  def test_a_skipped_status_never_replaces_another_events_result
    path = "/repos/acme/w/commits/#{SHA}/status"
    read = ->(list) {
      @gitea.set_statuses(path, list)
      @client.get("#{path}?per_page=100&page=1").body["statuses"].map { _1.values_at("context", "state") }
    }
    failed = gitea_status("ci / ci (pull_request)", "failure", 0, at: "2026-12-01T10:00:00Z")
    green = gitea_status("ci / ci (pull_request)", "success", 0, at: "2026-12-01T10:00:00Z")
    skipped = gitea_status("ci / ci (push)", "skipped", 1, at: "2026-12-01T10:30:00Z")
    [[failed, skipped], [skipped, failed]].each do |order|
      assert_equal [["ci / ci", "failure"]], read.(order), "a newer skipped must not turn a failure green"
    end
    assert_equal [["ci / ci", "success"]], read.([green, skipped])
    assert_equal [["ci / ci", "success"]], read.([skipped, green])
    assert_empty read.([skipped]), "a skipped job ran nothing: alone, its context is not reported"
    assert_empty read.([skipped, gitea_status("ci / ci (schedule)", "skipped", 2)])
  end

  # 2026-12-13, a real merge commit: its own run was green, then a branch pushed at the same commit
  # posted the SAME context from another run — pending, then skipped
  def test_a_skipped_run_posted_later_under_the_same_context_leaves_the_real_result_standing
    path = "/repos/acme/w/commits/#{SHA}/status"
    real = ->(state, at) { gitea_status("ci / ci (push)", state, 477, at: at) }
    later = %w[pending skipped].map { gitea_status("ci / ci (push)", _1, 652, at: "2026-12-13T05:51:20Z") }
    { "success" => "success", "failure" => "failure" }.each do |posted, want|
      @gitea.set_statuses(path, [real.("pending", "2026-12-13T04:03:46Z"), real.(posted, "2026-12-13T04:03:56Z"), *later])
      got = @client.get("#{path}?per_page=100&page=1").body["statuses"]

      assert_equal [["ci / ci", want, "https://ci/477"]], got.map { _1.values_at("context", "state", "target_url") }
    end
  end

  # a re-run is a new job under the same context: the newest job decides, also while it runs
  def test_a_re_run_replaces_the_job_it_re_ran
    path = "/repos/acme/w/commits/#{SHA}/status"
    failed = gitea_status("ci / ci (pull_request)", "failure", 1, at: "2026-12-13T00:31:11Z")
    again = ->(state) { gitea_status("ci / ci (pull_request)", state, 2, at: "2026-12-13T04:29:16Z") }
    { [failed, again.("pending")] => "pending",
[failed, again.("pending"), again.("success")] => "success", }.each do |list, want|
      @gitea.set_statuses(path, list)

      assert_equal [want], @client.get("#{path}?per_page=100&page=1").body["statuses"].map { _1["state"] }
    end
  end

  # 5 statuses of one second over 3 pages, handed over newest first: the client asks for the strict order, so the last
  # one of each job is the one read
  def test_the_statuses_are_read_by_their_number_across_pages
    @gitea.page_cap = 2
    path = "/repos/acme/w/commits/#{SHA}/status"
    rows = [["ci / a (push)", "pending"], ["ci / ci (push)", "pending"], ["ci / a (push)", "success"],
            ["ci / ci (push)", "failure"], ["ci / b (push)", "skipped"],]
    @gitea.set_list("#{path}es", rows.each.with_index(1).map { |(c, st), id| gitea_status(c, st, c).merge("id" => id) }.reverse)
    got = @client.get("#{path}?per_page=100&page=1").body["statuses"].map { _1.values_at("context", "state") }

    assert_equal [["ci / a", "success"], ["ci / ci", "failure"]], got.sort
    assert_equal [1, 2, 3], @gitea.requests.map { _1.first[/page=(\d+)/, 1].to_i }
  end

  def test_a_short_read_of_the_statuses_is_refused
    path = "/repos/acme/w/commits/#{SHA}/status"
    one = gitea_status("jenkins/ci", "success", 1).merge("id" => 1)
    { [one] => /counts 3 statuses .* but 1 were read/,
      # a status read twice hides one that was missed
      [one, one, one.merge("id" => 2)] => /counts 3 statuses .* but 2 were read/,
      [one.except("id")] * 3 => %r{status jenkins/ci has no id}, }.each do |list, refusal|
      @gitea.set_list("#{path}es", list, total: 3)
      e = assert_raises(N::Error) { @client.get("#{path}?per_page=100&page=1") }

      assert_match(refusal, e.message)
    end
  end

  def test_two_events_at_one_instant_with_different_states_raise_and_an_unreadable_time_raises
    path = "/repos/acme/w/commits/#{SHA}/status"
    @gitea.set_statuses(path, [gitea_status("ci / ci (pull_request)", "failure", 0),
                               gitea_status("ci / ci (push)", "success", 1),])
    e = assert_raises(N::Error) { @client.get("#{path}?per_page=100&page=1") }

    assert_match(/same time with different states/, e.message)
    @gitea.set_statuses(path, [gitea_status("ci / ci (pull_request)", "failure", 0, at: nil),
                               gitea_status("ci / ci (push)", "success", 1),])
    e = assert_raises(N::Error) { @client.get("#{path}?per_page=100&page=1") }

    assert_match(/no readable time/, e.message)
  end

  def test_two_events_at_one_instant_with_one_state_are_one_status
    path = "/repos/acme/w/commits/#{SHA}/status"
    @gitea.set_statuses(path, [gitea_status("ci / ci (pull_request)", "success", 0),
                               gitea_status("ci / ci (push)", "success", 1),])

    assert_equal ["ci / ci"], @client.get("#{path}?per_page=100&page=1").body["statuses"].map { _1["context"] }
  end

  def gitea_status(context, state, n, at: "2026-12-01T10:00:00Z")
    { "context" => context, "status" => state, "created_at" => at, "updated_at" => at, "target_url" => "https://ci/#{n}" }
  end

  # Gitea reports a queued and a running Actions job both as `pending`; only Gitea's own description tells them
  # apart (services/actions/commit_status.go). Nothing else is guessed: another text, another CI, or a state that is not
  # pending is not queued.
  def test_a_pending_actions_status_is_queued_only_by_giteas_own_waiting_texts
    path = "/repos/acme/w/commits/#{SHA}/status"
    cases = [["ci / ci (pull_request)", "pending", "Waiting to run", true],
             ["ci / ci (pull_request)", "pending", "Waiting for needed jobs", true],
             ["ci / ci (pull_request)", "pending", "Blocked by required conditions", true],
             ["ci / ci (pull_request)", "pending", "In progress", false],
             ["ci / ci (pull_request)", "pending", "Canceling", false],
             ["ci / ci (pull_request)", "pending", "Something new", false],
             ["ci / ci (pull_request)", "pending", nil, false],
             ["ci / ci (pull_request)", "success", "Waiting to run", false],
             ["jenkins/ci", "pending", "Waiting to run", false],]
    cases.each do |context, state, description, want|
      @gitea.set_statuses(path, [gitea_status(context, state, 0).merge("description" => description)])
      got = @client.get("#{path}?per_page=100&page=1").body["statuses"].first
      assert_equal want, got["queued"], [context, state, description].inspect
    end
  end

  # a pending Actions status whose text is none of Gitea's (waiting or running) says so; the others say nothing
  def test_a_pending_actions_status_with_an_unknown_text_is_said_and_the_known_ones_are_not
    path = "/repos/acme/w/commits/#{SHA}/status"
    cases = [["ci / ci (pull_request)", "pending", "Something new", "state text not recognised: \"Something new\""],
             ["ci / ci (pull_request)", "pending", "", "state text not recognised: \"\""],
             ["ci / ci (pull_request)", "pending", nil, "state text not recognised: \"\""],
             ["ci / ci (pull_request)", "pending", "y" * 100, "state text not recognised: #{('y' * 80).inspect}"],
             ["ci / ci (pull_request)", "pending", "In progress", nil],
             ["ci / ci (pull_request)", "pending", "Canceling", nil],
             ["ci / ci (pull_request)", "pending", "Waiting to run", nil],
             ["ci / ci (pull_request)", "success", "Something new", nil],
             ["jenkins/ci", "pending", "Something new", nil],]
    cases.each do |context, state, description, want|
      @gitea.set_statuses(path, [gitea_status(context, state, 0).merge("description" => description)])
      got = @client.get("#{path}?per_page=100&page=1").body["statuses"].first
      msg = [context, state, description].inspect
      want ? assert_equal(want, got["unrecognised"], msg) : assert_nil(got["unrecognised"], msg)
    end
  end

  def test_check_runs_are_an_empty_list_without_a_request
    before = @gitea.requests.size
    body = @client.get("/repos/acme/w/commits/#{SHA}/check-runs?per_page=100&page=1").body
    assert_equal({ "total_count" => 0, "check_runs" => [] }, body)
    assert_equal before, @gitea.requests.size, "Gitea has no check runs: nothing is asked"
  end

  def test_the_timeline_is_the_issue_events_the_close_reason_reads
    @gitea.set_list("/repos/acme/w/issues/7/timeline", [
                      { "type" => "comment", "created_at" => "2026-12-01T10:00:00Z", "user" => { "login" => "a" } },
                      { "type" => "close", "created_at" => "2026-12-01T11:00:00Z", "user" => { "login" => "robert" } },
                      { "type" => "reopen", "created_at" => "2026-12-01T12:00:00Z", "user" => { "login" => "robert" } },
                      { "type" => "delete_branch", "created_at" => "2026-12-01T13:00:00Z", "user" => { "login" => "robert" } },
                    ])
    got = @client.get("/repos/acme/w/issues/7/events?per_page=100").body
    assert_equal [%w[closed robert], %w[reopened robert], %w[head_ref_deleted robert]],
                 got.map { [_1["event"], _1.dig("actor", "login")] }
    assert_equal "2026-12-01T11:00:00Z", got.first["created_at"]
  end

  def test_a_branch_head_and_the_compare_relation
    @gitea.set("/repos/acme/w/branches/feat/x", { "name" => "feat/x", "commit" => { "id" => SHA, "message" => "m" } })
    # the poller encodes the name as a form component (feat%2Fx); Gitea's route takes the name as a path (feat/x)
    assert_equal SHA, @client.get("/repos/acme/w/branches/feat%2Fx").body.dig("commit", "sha")
    assert_equal "/repos/acme/w/branches/feat/x", @gitea.paths.last
    c = "c3" * 20
    {
      [SHA, SHA, SHA] => "identical", [SHA, SHA, c] => "ahead", [c, SHA, SHA] => "behind", [SHA, "d4" * 20, c] => "diverged",
    }.each do |(from, base, to), relation|
      @gitea.set("/repos/acme/w/compare/#{from}...#{to}", { "total_commits" => 1, "merge_base_commit" => { "sha" => base } })
      assert_equal relation, @client.get("/repos/acme/w/compare/#{from}...#{to}").body["status"], relation
    end
    @gitea.set("/repos/acme/w/compare/#{c}...#{SHA}", { "total_commits" => 0 })
    assert_raises(N::Error) { @client.get("/repos/acme/w/compare/#{c}...#{SHA}") }
  end

  def test_a_path_with_no_mapping_raises_and_sends_nothing
    %w[/repos/acme/w/pulls /repos/acme/w/check-suites/5 /orgs/acme /repos/acme/w/commits/abc/comments].each do |path|
      e = assert_raises(N::Error) { @client.get(path) }
      assert_match(/Gitea: no mapping for #{Regexp.escape(path)}/, e.message)
    end
    assert_empty @gitea.requests
  end
end
