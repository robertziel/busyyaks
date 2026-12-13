# frozen_string_literal: true

require "test_helper"
require "rack/test"
require "tmpdir"
require "socket"
require "busyyaks/git_hosts"
require_relative "../support/fake_github"
require_relative "../support/fake_gitea"

# the one transport both providers take: each request goes to the fake of its host
class GitHostsRoutedHttp
  def initialize(github, gitea) = (@github = github; @gitea = gitea)
  def get(url, headers) = (url.start_with?("https://gitea") ? @gitea : @github).get(url, headers)
end

# Over HTTP: Settings → Git hosts reads the connection from the database and connects / disconnects through
# the github service's socket (a real GitHosts::Server here, GitHub faked) — the token never comes back.
class GitHostsApiTest < Minitest::Test
  include DBReset
  include Rack::Test::Methods
  include HanamiApp
  include SignIn

  def setup
    super
    @db = Hanami.app["db.gateway"].connection
    GitHostFixture.none!(@db)
    @dir = Dir.mktmpdir("git-hosts-api")
    @store = Busyyaks::GitHosts::Store.new(File.join(@dir, "secrets"))
    gh = FakeGithub.new
    gh.set("/user", { "login" => "octocat" })
    @gitea = FakeGitea.new
    @gitea.set("/user", { "login" => "gitea-bot" })
    @sock = File.join(@dir, "gh.sock")
    @server = UNIXServer.new(@sock)
    Busyyaks::GitHosts::Server.new(db: @db, store: @store, socket: @server, http: GitHostsRoutedHttp.new(gh, @gitea)).start
    @old_sock = ENV.fetch("GIT_HOSTS_SOCKET", nil)
    ENV["GIT_HOSTS_SOCKET"] = @sock
    sign_in
  end

  def teardown
    @server.close
    ENV["GIT_HOSTS_SOCKET"] = @old_sock
    FileUtils.rm_rf(@dir)
    super
  end

  def call(verb, body = nil, path = "/api/settings/git-hosts")
    send(verb, path, body && JSON.generate(body),
         { "CONTENT_TYPE" => "application/json", "HTTP_ACCEPT" => "application/json",
           "HTTP_X_CSRF_TOKEN" => shell_csrf_token, })
    [last_response.status, JSON.parse(last_response.body)]
  end

  def test_connect_show_disconnect
    status, body = call(:get)
    assert_equal [200, []], [status, body["connections"]]
    assert_equal [true, true, false], body["providers"].map { _1["available"] }

    status, body = call(:post, { provider: "github", token: "ghp_secret_wxyz" })
    assert_equal [200, "octocat", "…wxyz"], [status, body.dig("connection", "login"), body.dig("connection", "token_hint")]
    refute_includes last_response.body, "ghp_secret", "the token never comes back"
    assert_equal "ghp_secret_wxyz", @store.token("github")
    _, body = call(:get)
    assert_equal ["github", nil], [body.dig("connections", 0, "provider"), body["collector"]]

    status, body = call(:post, { provider: "gitea", token: "gitea-bot-token", base_url: "https://gitea.example.test" })
    assert_equal [200, "gitea-bot", %w[github gitea]], [status, body.dig("connection", "login"), body["connections"].map {
      _1["provider"] },]
    assert_equal [422, true], call(:post, { provider: "gitea", token: "x", base_url: "http://gitea.example.test" }).then { |s, b| [s, b["error"].include?("server URL")] }
    assert_equal [200, { "ok" => true, "login" => "gitea-bot", "same" => true }],
call(:post, nil, "/api/settings/git-hosts/gitea/test")
    assert_equal [200, %w[github]], call(:delete, nil, "/api/settings/git-hosts/gitea").then { |s, b| [s, b["connections"].map {
      _1["provider"] },] }

    status, body = call(:post, { provider: "gitlab", token: "x" })
    assert_equal [422, "GitLab is coming soon: it cannot be connected yet"], [status, body["error"]]

    assert_equal [200, { "connections" => [] }], call(:delete, nil, "/api/settings/git-hosts/github")
    assert_empty Busyyaks::GitHosts.connections(@db)
  end

  def test_a_down_github_service_is_503_and_changes_nothing
    ENV["GIT_HOSTS_SOCKET"] = File.join(@dir, "gone.sock")
    status, body = call(:post, { provider: "github", token: "t" })
    assert_equal 503, status
    assert_match(/github service is not running/, body["error"])
    assert_equal 503, call(:delete, nil, "/api/settings/git-hosts/github").first
    assert_empty Busyyaks::GitHosts.connections(@db)
  end
end
