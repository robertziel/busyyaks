# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "socket"
require "busyyaks/git_hosts"
require "busyyaks/git_hosts_api"
require "busyyaks/ci_checks"
require "busyyaks/ci_settings"
require "minitest/mock"
require_relative "../support/fake_github"
require_relative "../support/fake_gitea"

# GitHub and Gitea connected at once — one connection per provider, a Gitea server named by its https URL,
# each disconnected on its own.
class GitHostsGiteaTest < Minitest::Test
  include DBReset
  H = Busyyaks::GitHosts

  # the one transport both providers take: each request goes to the fake of its host
  class Both
    def initialize(github, gitea) = (@github = github; @gitea = gitea)
    def get(url, headers) = (url.start_with?("https://gitea") ? @gitea : @github).get(url, headers)
  end

  def setup
    super
    @db = Hanami.app["db.gateway"].connection
    @dir = Dir.mktmpdir("git-hosts-gitea")
    @store = H::Store.new(File.join(@dir, "secrets"))
    @gh = FakeGithub.new
    @gh.set("/user", { "login" => "octocat" })
    @gitea = FakeGitea.new
    @gitea.set("/user", { "login" => "gitea-bot" })
    @http = Both.new(@gh, @gitea)
    GitHostFixture.none!(@db)
  end

  def teardown
    FileUtils.rm_rf(@dir)
    super
  end

  def connect_github
    H.connect!(db: @db, store: @store, provider: "github", token: "ghp_secret_abcd", author: "op", http: @http)
  end

  def connect_gitea(url = "https://gitea.example.test", token: "gta_secret_wxyz")
    H.connect!(db: @db, store: @store, provider: "gitea", token: token, base_url: url, author: "op", http: @http)
  end

  def test_both_are_connected_at_once_each_with_its_own_token_file_and_row
    gh = connect_github
    gt = connect_gitea("https://Gitea.Example.test/")
    assert_equal %w[github gitea], H.connections(@db).map { _1[:provider] }
    assert_equal [nil, nil, "https://gitea.example.test", "gitea.example.test"],
gh.values_at(:base_url, :host) + gt.values_at(:base_url, :host)
    assert_equal %w[gitea gitea-bot …wxyz op Gitea], gt.values_at(:provider, :login, :token_hint, :author, :label)
    assert_equal "octocat", H.github_login(@db)
    assert_equal %w[ghp_secret_abcd gta_secret_wxyz], [@store.token("github"), @store.token("gitea")]
    assert_equal ["gitea.example.test"], H.hosts(@db)
    assert_equal "token gta_secret_wxyz", @gitea.requests.last.then { "token #{@store.token('gitea')}" }
    refute_includes @db[H::TABLE].all.map(&:to_s).join, "gta_secret", "no token in the database"
  end

  def test_a_connection_is_found_by_the_host_of_a_repo_id
    connect_github
    connect_gitea("https://gitea.example.test:3000")
    assert_equal "github", H.connection_for(@db, "acme/widget")[:provider]
    assert_equal "gitea", H.connection_for(@db, "gitea.example.test:3000/acme/widget")[:provider]
    assert_nil H.connection_for(@db, "gitea.example.test/acme/widget"), "another port is another server"
    assert_nil H.connection_for(@db, "other.example.test/acme/widget")
    assert_equal "Gitea (other.example.test) not connected — Settings → Git hosts",
H.not_connected_for("other.example.test/a/b")
    assert_equal "GitHub not connected — Settings → Git hosts", H.not_connected_for("a/b")
  end

  def test_disconnecting_one_keeps_the_other_and_every_change_stays_as_history
    connect_github
    connect_gitea
    H.disconnect!(db: @db, store: @store, author: "op", provider: "gitea")
    assert_equal %w[github], H.connections(@db).map { _1[:provider] }
    assert_nil @store.token("gitea")
    assert_equal "ghp_secret_abcd", @store.token("github")
    assert_equal 3, @db[H::TABLE].count
    connect_gitea("https://gitea2.example.test")
    assert_equal %w[gitea2.example.test], H.hosts(@db), "connecting again names the new server: one Gitea at a time"
    H.disconnect!(db: @db, store: @store, author: "op", provider: "github")
    assert_equal %w[gitea], H.connections(@db).map { _1[:provider] }
    assert_nil H.github_login(@db)
    assert_raises(H::Refused) { H.disconnect!(db: @db, store: @store, author: "op", provider: "nope") }
  end

  # the shape before a row with no provider disconnected everything up to it
  def test_a_row_with_no_provider_disconnects_every_provider_before_it
    insert = ->(provider, login, at) { @db[H::TABLE].insert(provider: provider, login: login, token_hint: "…x", author: "t", created_at: at) }
    insert.call("github", "old", 1)
    insert.call(nil, nil, 2)
    assert_empty H.connections(@db)
    insert.call("github", "new", 3)
    assert_equal ["new"], H.connections(@db).map { _1[:login] }
    @db[H::TABLE].insert(provider: "gitea", login: "g", base_url: "https://gitea.example.test", token_hint: "…y", author: "t",
created_at: 4)
    insert.call(nil, nil, 5)
    assert_empty H.connections(@db)
  end

  def test_a_server_url_must_be_https_host_with_an_optional_port
    ["http://gitea.example.test", "https://gitea.example.test/gitea", "https://u:p@gitea.example.test",
     "https://gitea.example.test?x=1", "https://gitea.example.test#x", "gitea.example.test", "", "https://",
     "https://-bad.example.test", "ftp://gitea.example.test", "https://gitea.example.test:port", nil,].each do |url|
      e = assert_raises(H::Refused, url.inspect) { connect_gitea(url) }
      assert_match(/server URL/, e.message, url.inspect)
    end
    assert_empty H.connections(@db)
    assert_nil @store.token("gitea")
    assert_equal "https://gitea.example.test:3000", H.base_url!(" https://GITEA.example.test:3000/ ")
    assert_equal "https://gitea.example.test", H.base_url!("https://gitea.example.test:443"), "the default port is dropped"
    e = assert_raises(H::Refused) {
      H.connect!(db: @db, store: @store, provider: "github", token: "t", base_url: "https://x.test", author: "op",
                  http: @http) }
    assert_match(/GitHub has no server URL/, e.message)
  end

  # a /user answer that is no JSON object is a refusal or "could not check", never a 500
  def test_a_user_answer_that_is_no_object_is_a_refusal_in_words
    %w[[] null 7].each do |raw|
      @gitea.set_raw("/user", raw)
      e = assert_raises(H::Unreachable, raw) { connect_gitea }
      assert_match(/\AGitea could not check the token: Gitea answered \/user with /, e.message, raw)
    end
    @gitea.fail_raw = [500, "[]"]
    assert_raises(H::Unreachable) { connect_gitea }
    assert_empty H.connections(@db)
    @gh.set("/user", [])
    assert_match(/without a login/, assert_raises(H::Refused) { connect_github }.message)
  end

  def test_gitea_refuses_a_rejected_token_and_cannot_check_when_the_server_is_down
    [[401, "token is required"], [403, "token does not have at least one of required scope(s)"]].each do |fail|
      @gitea.fail_with = fail
      e = assert_raises(H::Refused) { connect_gitea }
      assert_match(/\AGitea refused the token: Gitea rejected the token \(#{fail[0]}\)/, e.message)
    end
    @gitea.fail_with = [500, "boom"]
    assert_match(/\AGitea could not check the token: Gitea 500/, assert_raises(H::Unreachable) { connect_gitea }.message)
    @gitea.fail_with = nil
    @gitea.set("/user", {})
    assert_match(/without a login/, assert_raises(H::Refused) { connect_gitea }.message)
    assert_raises(H::Refused) { connect_gitea(token: " ") }
    assert_empty H.connections(@db)
    assert_nil @store.token("gitea")
  end

  def test_test_asks_each_providers_stored_token_again
    connect_github
    connect_gitea
    assert_equal({ ok: true, login: "gitea-bot", same: true }, H.test!(db: @db, store: @store, provider: "gitea", http: @http))
    @gitea.set("/user", { "login" => "someone" })
    assert_equal({ ok: true, login: "someone", same: false }, H.test!(db: @db, store: @store, provider: "gitea", http: @http))
    assert_equal({ ok: true, login: "octocat", same: true }, H.test!(db: @db, store: @store, provider: "github", http: @http))
    H.disconnect!(db: @db, store: @store, author: "op", provider: "gitea")
    assert_match(/Gitea not connected/, assert_raises(H::Refused) {
      H.test!(db: @db, store: @store, provider: "gitea", http: @http) }.message)
  end

  def test_gitea_collects_nothing_and_says_so
    gitea = H.provider!("gitea", http: @http)
    assert_equal({}, gitea.collect(db: @db, login: "x", token: "t", since: Date.new(2026, 12, 1)))
    assert_equal ["gitea: no account network to collect (PR states and CI are polled)"],
gitea.report({}, since: nil, seconds: 0)
    assert_equal [{ key: "github", label: "GitHub", available: true, note: nil, server: false },
                  { key: "gitea", label: "Gitea", available: true, note: nil, server: true },
                  { key: "gitlab", label: "GitLab", available: false, note: "coming soon", server: false },], H.listing
  end

  def test_gitea_polls_its_rows_with_each_part_failing_alone_and_the_tick_recorded
    connect_gitea
    gitea = H.provider!("gitea", http: @http)
    ci = Busyyaks::CiSettings.parse!("max_pending_minutes" => 60)
    gate = Busyyaks::GithubPollers.new(db: @db, host: "gitea.example.test")
    assert_equal({ polled: 0, failed: [] }, gitea.poll(db: @db, token: "t", gate: gate, interval: 60, ci: ci, base_url: "https://gitea.example.test"))
    assert_equal ["pr_pollers:gitea.example.test"], @db[:gh_pollers].select_map(:name), "the tick is recorded under its host"
    Busyyaks::CiChecks::Poller.stub(:new, ->(**) { raise "db gone" }) do
      out = gitea.poll(db: @db, token: "t", gate: gate, interval: 60, ci: ci, base_url: "https://gitea.example.test")
      assert_equal ["ci checks: RuntimeError: db gone"], out[:failed]
    end
    assert_equal({ polled: 0, failed: [] }, H.provider!("gitea").poll(db: @db, token: "t", gate: gate, interval: 60, ci: ci,
                                                                     base_url: "https://gitea.example.test"))
  end

  def test_a_gitea_pr_is_read_live_for_the_preview_through_its_own_connection
    connect_github
    connect_gitea
    sha = "a1" * 20
    @gitea.set("/repos/acme/w/pulls/7", { "title" => "T", "body" => "b", "state" => "open", "draft" => false, "merged" => false,
                                         "mergeable" => true, "additions" => 1, "deletions" => 1, "changed_files" => 1,
                                         "head" => { "sha" => sha, "ref" => "f" },
                                         "base" => { "sha" => "b2" * 20, "ref" => "main" }, })
    @gitea.set_list("/repos/acme/w/pulls/7/files",
[{ "filename" => "a.rb", "status" => "modified", "additions" => 1, "deletions" => 1 }])
    @gitea.set_text("/repos/acme/w/pulls/7.diff", "diff --git a/a.rb b/a.rb\n--- a/a.rb\n+++ b/a.rb\n@@ -1 +1 @@\n-a\n+b\n")
    out = H.pr_diff(db: @db, store: @store, repo: "gitea.example.test/acme/w", number: 7, http: @http)
    assert_equal ["T", "open", sha, "main"], out.values_at(:title, :state, :head, :base)
    assert_equal [["a.rb", "@@ -1 +1 @@\n-a\n+b"]], out[:files].map { _1.values_at(:path, :patch) }
    assert_empty @gh.requests.grep(/acme/), "GitHub was not asked for a Gitea PR"
    assert_match(/Gitea \(other.example.test\) not connected/,
                 assert_raises(H::Refused) {
                   H.pr_diff(db: @db, store: @store, repo: "other.example.test/acme/w", number: 7, http: @http) }.message)
    @gitea.fail_with = [500, "boom"]
    assert_match(/the PR could not be read: Gitea 500/,
                 assert_raises(H::Unreachable) {
                   H.pr_diff(db: @db, store: @store, repo: "gitea.example.test/acme/w", number: 7, http: @http) }.message)
  end

  # what Settings shows for a server that cannot be reached is plain words, the details only in the log
  def test_connecting_to_an_unreachable_server_answers_in_plain_words
    tls = "SSL_connect returned=1 errno=0 peeraddr=172.17.0.23:8080 state=SSLv3/TLS write client hello: wrong version number"
    log = []
    http = Busyyaks::GithubNetwork::Http.new(label: "Gitea", log: ->(line) { log << line })
    Net::HTTP.stub(:start, ->(*, **) { raise OpenSSL::SSL::SSLError, tls }) do
      e = assert_raises(H::Unreachable) do
        H.connect!(db: @db, store: @store, provider: "gitea", token: "gitea-bot-token", base_url: "https://gitea.example.test:8080",
                   author: "op", http: http)
      end
      want = "Gitea could not check the token: Gitea unreachable: TLS handshake failed — " \
             "does the server speak https on that port?"
      assert_equal want, e.message
      %w[Errno:: OpenSSL:: SSL_connect peeraddr 172.17].each { refute_includes e.message, _1 }
    end
    assert_match(/peeraddr=172\.17\.0\.23:8080/, log.fetch(0))
    assert_empty H.connections(@db), "nothing was connected"
  end

  def test_the_socket_and_the_api_connect_a_server_and_disconnect_one_provider
    path = File.join(@dir, "gh.sock")
    server = UNIXServer.new(path)
    H::Server.new(db: @db, store: @store, socket: server, http: @http).start
    env = TestEnv.set("GIT_HOSTS_SOCKET" => path)
    status, body = Busyyaks::GitHostsAPI.connect(
{ "provider" => "gitea", "token" => "gitea-bot-token", "base_url" => "https://gitea.example.test" }, by: "op")
    assert_equal [200, "gitea-bot", ["gitea"]], [status, body.dig("connection", "login"), body["connections"].map {
      _1["provider"] },]
    status, body = Busyyaks::GitHostsAPI.connect({ "provider" => "gitea", "token" => "t" }, by: "op")
    assert_equal [422, "the server URL must be https://host or https://host:port (no user, path, query or fragment): \"\""],
[status, body["error"]]
    Busyyaks::GitHostsAPI.connect({ "provider" => "github", "token" => "ghp_x" }, by: "op")
    _, show = Busyyaks::GitHostsAPI.show(db: @db)
    assert_equal %w[github gitea], show[:connections].map { _1[:provider] }
    assert_equal [200, { "ok" => true, "login" => "gitea-bot", "same" => true }], Busyyaks::GitHostsAPI.test("gitea", by: "op")
    assert_equal [200, %w[github]], Busyyaks::GitHostsAPI.disconnect("gitea", by: "op").then { |s, b| [s, b["connections"].map { _1["provider"] }] }
    assert_equal 422, Busyyaks::GitHostsAPI.disconnect("nope", by: "op").first
  ensure
    server&.close
    TestEnv.restore(env) if env
  end
end
