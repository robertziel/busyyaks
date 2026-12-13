# frozen_string_literal: true

require "test_helper"
require "rack/test"
require "tmpdir"
require "socket"
require "minitest/mock"
require "busyyaks/git_hosts"
require_relative "../support/ci_checks_case"
require_relative "../support/fake_gitea"
require_relative "../support/fake_github"

# A project with TWO remotes — origin / the local mirror (role `local`) on the connected Gitea, upstream (role
# `public`) on github.com, both hosts connected — end to end: the roles, kanban_pr_assign, the PR flags and CI read from the
# host of each PR, the approval gates, the card's links and the PR preview. The web app is the real one; GitHub and Gitea
# are fakes behind the transports.
class TwoRemotesTest < Minitest::Test
  include CiChecksCase
  include Rack::Test::Methods
  include HanamiApp
  include JsonApi
  include SignIn

  HOST = "gitea.example.test"
  MIRROR = "#{HOST}/acme/w_mirror".freeze
  MIRROR_GIT = "git@#{HOST}:acme/w_mirror.git"
  PUBLIC_GIT = "https://github.com/o/w.git"
  LOCAL_PR = "https://#{HOST}/acme/w_mirror/pulls/7"
  MERGED_LOCAL_PR = "https://#{HOST}/acme/w_mirror/pulls/8"
  PUBLIC_PR = "https://github.com/o/w/pull/5"
  SHA = "a1" * 20
  MERGE_SHA = "c3" * 20
  PUBLIC_SHA = "d4" * 20
  PS = Busyyaks::PrStates

  def ci_settings = Busyyaks::CiSettings.parse!("max_pending_minutes" => 60)
  # the checks that gate each repo: the board of g-w names them
  def ci_required = { "o/r" => ["jenkins/ci"], "o/w" => ["gates"], MIRROR => ["jenkins/ci"] }

  def setup
    super
    @conn[:git_host_connections].insert(provider: "gitea", login: "bot", base_url: "https://#{HOST}", token_hint: "…t",
                                        author: "t", created_at: 0)
    @dir = File.realpath(Dir.mktmpdir("two-remotes-w"))
    @conn[:projects].insert(slug: "g-w", path: @dir, remote: MIRROR_GIT, pr_remote: MIRROR_GIT, own: true,
                            commits_window: 0, mine_window: 0, dirty: 0, scanned_at: 0)
    @conn[:projects].where(slug: "g-w").update(local_mode: "own", local_repo: MIRROR_GIT, public_repo: PUBLIC_GIT,
                                               public_head: PUBLIC_GIT, local_base: "local", public_base: "main",
                                               branches: JSON.generate(%w[feat/x]), default_ref: "main", git_error: nil,
                                               scanned_at: 1)
    a_second_earlier { @kb.board_save("g-w", GreenCi.fixture("local_v4", ci: ci_required), by: "operator") }
    @gitea = FakeGitea.new
    @gclient = Busyyaks::GiteaClient.new(token: "t", base_url: FakeGitea::BASE, http: @gitea)
    @ggate = Busyyaks::GithubPollers.new(db: @conn, host: HOST, clock: -> { @now })
    @gci = CK::Poller.new(db: @conn, client: @gclient, gate: @ggate, wanted_for: 600, ci: ci_settings, host: HOST, clock: -> {
      @now })
    @gstates = PS::Poller.new(db: @conn, client: @gclient, gate: @ggate, wanted_for: 600, host: HOST, clock: -> { @now })
    @steps = CK.steps(@kb.board_of("g-w"))
    sign_in
  end

  def teardown
    FileUtils.rm_rf(@dir)
    super
  end

  def card_on(column)
    id = @kb.create(slug: "g-w", title: "two remotes", by: "lead", column: column)
    @kb.update(id, { "assignee" => "lead" }, by: "lead")
    id
  end

  def gitea_pr(number, **more)
    { "number" => number, "title" => "t", "state" => "open", "merged" => false, "draft" => false, "mergeable" => true,
      "html_url" => "https://#{HOST}/acme/w_mirror/pulls/#{number}", "head" => { "ref" => "feat/x", "sha" => SHA },
      "base" => { "ref" => "local", "sha" => "b2" * 20 }, }.merge(more.transform_keys(&:to_s))
  end

  def jenkins(state = "success") = [{ "context" => "jenkins/ci", "status" => state, "created_at" => finish_at(@now - 50),
                                       "updated_at" => finish_at(@now - 40), "target_url" => CI_URL, }]

  # Gitea answers: the open local PR #7 and the merged local PR #8 (merge commit MERGE_SHA), jenkins/ci green on each
  def serve_gitea
    @gitea.set("/repos/acme/w_mirror/pulls/7", gitea_pr(7))
    @gitea.set("/repos/acme/w_mirror/pulls/8", gitea_pr(8, state: "closed", merged: true, merged_at: "2026-11-09T10:00:00Z",
                                                          merge_commit_sha: MERGE_SHA))
    @gitea.set("/repos/acme/w_mirror/pulls/9", gitea_pr(9, state: "closed", merged: true, merged_at: "2026-11-09T10:00:00Z",
                                                          merge_commit_sha: MERGE_SHA))
    @gitea.set_statuses("/repos/acme/w_mirror/commits/#{SHA}/status", jenkins)
    @gitea.set_statuses("/repos/acme/w_mirror/commits/#{MERGE_SHA}/status", jenkins)
  end

  # GitHub answers: the open public PR #5 on o/w, its `gates` check green (the public repo's required context)
  def serve_github
    @http.pulls = [PUB.merge("head" => { "sha" => PUBLIC_SHA })]
    @http.statuses_by_sha = { PUBLIC_SHA => [{ "state" => "success", "context" => "gates",
"updated_at" => finish_at(@now - 5), }] }
  end

  def poll_both
    [@states, @gstates, @poller, @gci].each(&:run)
  end

  # ask the gate, let each host's poller answer what was asked, until the answer stops waiting (the public gate asks for
  # the local PR first, then for the public one)
  def settle(card, step)
    answer = nil
    3.times do
      answer = @port.approval_checks(@kb.card(card), step)
      break unless answer[:state] == "unpolled"

      poll_both
    end
    answer
  end

  def test_the_roles_name_the_repo_of_each_host_and_assign_refuses_a_pr_under_the_other_role
    roles = Busyyaks::Kanban.pr_roles(@conn).pr_roles({ project_slug: "g-w" })
    assert_equal [[MIRROR], ["o/w"]], [roles["local"][:repos], roles["public"][:repos]]
    id = card_on("doing")
    assert_match(%r{a public PR is on o/w, not on #{Regexp.escape(MIRROR)}},
                 assert_raises(AgentsKanban::Invalid) { @kb.assign_pr(id, url: LOCAL_PR, role: "public", by: "lead") }.message)
    assert_match(%r{a local PR is on #{Regexp.escape(MIRROR)}, not on o/w},
                 assert_raises(AgentsKanban::Invalid) { @kb.assign_pr(id, url: PUBLIC_PR, role: "local", by: "lead") }.message)
    assert_nil (@kb.card(id)[:metadata] || {})["prs"], "a refusal writes nothing"
    @kb.assign_pr(id, url: LOCAL_PR, role: "local", by: "lead")
    @kb.assign_pr(id, url: PUBLIC_PR, role: "public", by: "lead")
    assert_equal [[LOCAL_PR, MIRROR, 7, "local"], [PUBLIC_PR, "o/w", 5, "public"]],
                 @kb.card(id)[:metadata]["prs"].map { |p| p.values_at("url", "repo", "number", "role") }
    again = @kb.assign_pr(id, url: LOCAL_PR.sub("/pulls/", "/pull/"), role: "local", by: "lead")
    assert_equal [LOCAL_PR], again[:metadata]["prs"].select { _1["role"] == "local" }.map { _1["url"] },
                 "the other path word is the same PR"
  end

  def test_the_card_json_links_each_pr_and_the_repo_to_its_own_host
    id = card_on("doing")
    @kb.assign_pr(id, url: LOCAL_PR, role: "local", by: "lead")
    @kb.assign_pr(id, url: PUBLIC_PR, role: "public", by: "lead")
    @kb.comment(id, body: "on feat/x and PR #9", author: "lead")
    serve_gitea
    serve_github
    api(:get, "/api/cards/#{id}") # asks the PR flags' readers: a row per PR
    poll_both
    links = Busyyaks::Clock.stub(:epoch, @now) { api(:get, "/api/cards/#{id}")["links"] } # the pollers' clock
    by_kind = ->(k) { links.select { |l| l["kind"] == k } }
    assert_equal ["https://#{HOST}/acme/w_mirror"], by_kind.("repo").map { _1["url"] }.grep(%r{\Ahttps://}),
                 "the repo the work is pushed to, on its own host"
    assert_equal ["https://#{HOST}/acme/w_mirror/src/branch/feat/x"], by_kind.("branch").map { _1["url"] }
    prs = by_kind.("pr").to_h { |l| [l["url"], l.values_at("group", "provider")] }
    assert_equal [LOCAL_PR, PUBLIC_PR].sort, prs.keys.sort, "the assigned PRs are the rows"
    comment = api(:get, "/api/cards/#{id}")["activity"].find { _1["kind"] == "comment" }["body_html"]
    assert_includes comment, %(href="https://#{HOST}/acme/w_mirror/pulls/9"),
"a bare PR #9 follows the work repo's host and path word"
    assert_includes comment, %(href="https://#{HOST}/acme/w_mirror/src/branch/feat/x")
    assert_equal %w[local gitea], prs.fetch(LOCAL_PR)
    assert_equal %w[public github], prs.fetch(PUBLIC_PR)
    states = by_kind.("pr").to_h { |l| [l["url"], l["tags"].map { _1["text"] }] }
    assert_equal %w[local open], states.fetch(LOCAL_PR).first(2), states.inspect
    assert_equal %w[public open], states.fetch(PUBLIC_PR).first(2), states.inspect
    assert_equal ["acme/w_mirror"], api(:get, "/api/projects/g-w")["project"]["repo_url"].to_s.then { [_1.delete_prefix("https://#{HOST}/")] }
  end

  def test_pr_states_and_ci_are_read_from_the_host_of_each_pr_and_only_from_it
    id = card_on("local_human_review")
    @kb.assign_pr(id, url: LOCAL_PR, role: "local", by: "lead")
    other = card_on("public_human_review")
    @kb.assign_pr(other, url: MERGED_LOCAL_PR, role: "local", by: "lead")
    @kb.assign_pr(other, url: PUBLIC_PR, role: "public", by: "lead")
    [id, other].each { |c| api(:get, "/api/cards/#{c}") } # asks the readers: a row per PR
    serve_gitea
    serve_github
    settle(id, @steps.first) # and the CI gate's: the local PR on Gitea
    settle(other, @steps.last) # the merged local PR on Gitea, then the public one on GitHub
    rows = @conn[:gh_pr_checks].where(Sequel.|({ repo: MIRROR },
{ repo: "o/w" })).order(:repo).select_map(%i[repo ref head state])
    assert_includes rows, [MIRROR, "pr:7", SHA, "success"], rows.inspect
    assert_includes rows, ["o/w", "pr:5", PUBLIC_SHA, "success"], rows.inspect
    assert_equal [MIRROR, "o/w"].sort, @conn[:gh_pr_states].where(ref: %w[pr:7 pr:5]).select_map(:repo).sort
    assert_empty @http.requests.grep(/w_mirror|gitea/), "GitHub was never asked for the Gitea mirror"
    assert_empty @gitea.paths.grep(%r{/repos/o/w}), "Gitea was never asked for the public repo"
    assert_empty @gitea.paths.grep(/check-runs/), "Gitea has no check runs"
  end

  def test_the_approval_gates_read_gitea_for_the_local_gate_and_github_for_the_public_one
    local_card = card_on("local_human_review")
    @kb.assign_pr(local_card, url: LOCAL_PR, role: "local", by: "lead")
    public_card = card_on("public_human_review")
    @kb.assign_pr(public_card, url: MERGED_LOCAL_PR, role: "local", by: "lead")
    @kb.assign_pr(public_card, url: PUBLIC_PR, role: "public", by: "lead")
    local_step, _deploy, public_step = @steps
    serve_gitea
    serve_github
    local = settle(local_card, local_step)
    assert_equal ["success", "passed: jenkins/ci", SHA], local.values_at(:state, :detail, :head), local.inspect
    public = settle(public_card, public_step)
    assert_equal "success", public[:state], public.inspect
    assert_equal PUBLIC_SHA, public[:head]
    assert_includes @gitea.paths, "/repos/acme/w_mirror/pulls/7"
    deploy_card = card_on("deploy_check")
    @kb.assign_pr(deploy_card, url: "https://#{HOST}/acme/w_mirror/pulls/9", role: "local", by: "lead")
    deploy = settle(deploy_card, @steps[1])
    assert_equal "success", deploy[:state], deploy.inspect
    assert_includes @gitea.paths, "/repos/acme/w_mirror/commits/#{MERGE_SHA}/statuses",
"Local: Deploy check reads the merge commit"
  end

  def test_the_commit_and_the_project_page_link_to_the_gitea_host
    @conn[:commits].insert(sha: SHA, project_slug: "g-w", subject: "s", author: "a", email: "a@x", committed_at: 1, mine: true)
    get "/commit/#{SHA}"
    assert_equal [302, "https://#{HOST}/acme/w_mirror/commit/#{SHA}"], [last_response.status, last_response.headers["location"]]
    j = api(:get, "/api/projects/g-w")
    assert_equal "https://#{HOST}/acme/w_mirror", j["project"]["repo_url"]
    assert_equal ["https://#{HOST}/acme/w_mirror/commit/#{SHA}"], j["commits"].map { _1["url"] }
  end
end

# the PR preview (GET /api/cards/:id/pr) of each PR of the two-remote card reads its own host, through the github
# service's socket (a real GitHosts::Server, both providers connected)
class TwoRemotesPreviewTest < Minitest::Test
  include DBReset
  include Rack::Test::Methods
  include HanamiApp
  include JsonApi
  include SignIn

  class Both
    def initialize(github, gitea) = (@github = github; @gitea = gitea)
    def get(url, headers) = (url.start_with?("https://gitea") ? @gitea : @github).get(url, headers)
  end

  GITEA_PR = "https://gitea.example.test/acme/w_mirror/pulls/7"
  GITHUB_PR = "https://github.com/o/w/pull/5"

  def setup
    super
    @db = Hanami.app["db.gateway"].connection
    GitHostFixture.none!(@db)
    @dir = Dir.mktmpdir("two-remotes")
    @gh = FakeGithub.new
    @gh.set("/user", { "login" => "octocat" })
    @gitea = FakeGitea.new
    @gitea.set("/user", { "login" => "bot" })
    @http = Both.new(@gh, @gitea)
    @store = Busyyaks::GitHosts::Store.new(File.join(@dir, "secrets"))
    @server = UNIXServer.new(File.join(@dir, "gh.sock"))
    Busyyaks::GitHosts::Server.new(db: @db, store: @store, socket: @server, http: @http).start
    @env = TestEnv.set("GIT_HOSTS_SOCKET" => File.join(@dir, "gh.sock"))
    sign_in
  end

  def teardown
    @server.close
    TestEnv.restore(@env)
    FileUtils.rm_rf(@dir)
    super
  end

  def pull(sha, ref, base) = { "title" => "T #{ref}", "body" => "b", "state" => "open", "changed_files" => 1, "draft" => false,
                               "mergeable" => true, "additions" => 1, "deletions" => 1,
                               "head" => { "sha" => sha, "ref" => ref }, "base" => { "sha" => "b" * 40, "ref" => base }, }

  def test_each_pr_is_previewed_from_its_own_host
    Busyyaks::GitHosts.connect!(db: @db, store: @store, provider: "github", token: "ghp_x_abcd", author: "op", http: @http)
    Busyyaks::GitHosts.connect!(db: @db, store: @store, provider: "gitea", token: "gitea-token", base_url: "https://gitea.example.test",
                                author: "op", http: @http)
    @gitea.set("/repos/acme/w_mirror/pulls/7", pull("a" * 40, "feat/x", "local"))
    @gitea.set_list("/repos/acme/w_mirror/pulls/7/files",
[{ "filename" => "a.rb", "status" => "modified", "additions" => 1, "deletions" => 1 }])
    @gitea.set_text("/repos/acme/w_mirror/pulls/7.diff",
"diff --git a/a.rb b/a.rb\n--- a/a.rb\n+++ b/a.rb\n@@ -1 +1 @@\n-a\n+b\n")
    @gh.set("/repos/o/w/pulls/5", pull("d" * 40, "feat/x", "main"))
    @gh.set("/repos/o/w/pulls/5/files?per_page=100&page=1", [{ "filename" => "b.rb", "status" => "added", "patch" => "@@" }])
    store.upsert_project(slug: "g/w", path: @dir, remote: "git@gitea.example.test:acme/w_mirror.git", branch: "main", own: true,
                         last_commit_at: 1, commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
    kb = Busyyaks::Kanban.default
    id = kb.create(slug: "g/w", title: "A", by: "op", column: "doing")
    meta = { "prs" => [{ "url" => GITEA_PR, "repo" => "gitea.example.test/acme/w_mirror", "number" => 7, "role" => "local" },
                       { "url" => GITHUB_PR, "repo" => "o/w", "number" => 5, "role" => "public" },] }
    kb.cards.where(id: id).update(metadata: JSON.generate(meta))
    local = api(:get, "/api/cards/#{id}/pr?url=#{Rack::Utils.escape(GITEA_PR)}")
    assert_equal 200, last_response.status, local.inspect
    assert_equal ["gitea.example.test/acme/w_mirror", 7, "T feat/x", "a" * 40, "a.rb"],
                 local.values_at("repo", "number", "title", "head") + [local["files"].first["path"]]
    assert_equal ["@@ -1 +1 @@\n-a\n+b"], local["files"].map { _1["patch"] }
    public = api(:get, "/api/cards/#{id}/pr?url=#{Rack::Utils.escape(GITHUB_PR)}")
    assert_equal 200, last_response.status, public.inspect
    assert_equal ["o/w", 5, "T feat/x", "d" * 40, "b.rb"],
public.values_at("repo", "number", "title", "head") + [public["files"].first["path"]]
    assert_empty @gh.requests.map(&:first).grep(/w_mirror/), "GitHub was not asked for the Gitea PR"
    assert_empty @gitea.paths.grep(%r{/repos/o/w}), "Gitea was not asked for the GitHub PR"
  end
end
