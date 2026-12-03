# frozen_string_literal: true

require "test_helper"
require "rack/test"
require "tmpdir"
require "socket"
require "busyyaks/git_hosts"
require "busyyaks/kanban"
require "busyyaks/github_pollers"
require "minitest/mock"
require_relative "../support/fake_github"

# Card 735 over HTTP: GET /api/cards/:id/pr reads a PR assigned to the card through the github service's socket (a real
# GitHosts::Server here, GitHub faked).
class PrPreviewApiTest < Minitest::Test
  include DBReset
  include Rack::Test::Methods
  include HanamiApp
  include JsonApi
  include SignIn

  URL = "https://github.com/o/r/pull/5"
  OTHER = "https://github.com/o/r/pull/6"

  def setup
    super
    @db = Hanami.app["db.gateway"].connection
    GitHostFixture.none!(@db)
    @dir = Dir.mktmpdir("pr-preview")
    @gh = github
    @store = Busyyaks::GitHosts::Store.new(File.join(@dir, "secrets"))
    @server = UNIXServer.new(File.join(@dir, "gh.sock"))
    Busyyaks::GitHosts::Server.new(db: @db, store: @store, socket: @server, http: @gh).start
    @env = TestEnv.set("GIT_HOSTS_SOCKET" => File.join(@dir, "gh.sock"))
    sign_in
    @card = assigned_card
  end

  def teardown
    @server.close
    TestEnv.restore(@env)
    FileUtils.rm_rf(@dir)
    super
  end

  def github
    gh = FakeGithub.new
    gh.set("/user", { "login" => "octocat" })
    gh.set("/repos/o/r/pulls/5", pull)
    gh.set("/repos/o/r/pulls/5/files?per_page=100&page=1", [{ "filename" => "a.rb", "status" => "added", "patch" => "@@" }])
    gh
  end

  def pull
    { "title" => "T", "body" => "**b** <script>x</script>", "state" => "open", "changed_files" => 1,
      "head" => { "sha" => "a" * 40, "ref" => "f" }, "base" => { "sha" => "b", "ref" => "main" }, }
  end

  def assigned_card
    store.upsert_project(slug: "g/r", path: @dir, remote: "https://github.com/o/r.git", branch: "main", own: true,
                         last_commit_at: 1, commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
    meta = { "prs" => [{ "url" => URL, "repo" => "o/r", "number" => 5, "role" => "pr" }] }
    kb = Busyyaks::Kanban.default
    id = kb.create(slug: "g/r", title: "A", by: "op", column: "doing")
    kb.cards.where(id: id).update(metadata: JSON.generate(meta))
    id
  end

  def connect
    Busyyaks::GitHosts.connect!(db: @db, store: @store, provider: "github", token: "ghp_x_abcd", author: "op", http: @gh)
  end
  def read(url = URL, id: @card) = api(:get, "/api/cards/#{id}/pr?url=#{Rack::Utils.escape(url)}")

  def test_an_assigned_pr_is_read_and_its_text_rendered_here
    connect
    j = read
    assert_equal 200, last_response.status, j.inspect
    assert_equal ["o/r", 5, "T", "a" * 40, 1], j.values_at("repo", "number", "title", "head", "files_total")
    assert_equal "a.rb", j["files"].first["path"]
    assert_includes j["body_html"], "<strong>b</strong>"
    refute_includes j["body_html"], "<script"
    refute j.key?("body")
  end

  def test_only_a_pr_assigned_to_the_card_is_asked_for
    connect
    before = @gh.counted
    assert_match(/not a PR assigned to card/, read(OTHER)["error"])
    assert_equal 404, last_response.status
    assert_equal 404, (read(id: 999_999) && last_response.status)
    assert_equal before, @gh.counted, "GitHub is not asked"
  end

  def test_every_unavailable_read_says_why
    assert_equal [422, "GitHub not connected — Settings → Git hosts"], [(j = read) && last_response.status, j["error"]]
    connect
    @gh.fail_with = [503, "Service Unavailable"]
    assert_match(/the PR could not be read/, read["error"])
    assert_equal 503, last_response.status
    @db[:gh_pollers].insert(name: Busyyaks::GithubPollers::NAME, ran_at: 1, calls: 0, not_modified: 0,
                            paused_until: Busyyaks::Clock.epoch + 900, error: "limit used up")
    before = @gh.counted
    assert_match(/polling paused until .*limit used up/, read["error"])
    assert_equal before, @gh.counted
    @server.close
    File.unlink(File.join(@dir, "gh.sock"))
    assert_match(/github service is not running/, read["error"])
    assert_equal 503, last_response.status
  end

  def test_a_rate_limit_met_by_a_preview_pauses_the_pollers_and_the_next_preview
    connect
    @gh.fail_with = [403, "API rate limit exceeded"]
    Busyyaks::Clock.stub(:epoch, 1_799_999_000) do # before the fake's reset
      assert_match(/the PR could not be read: polling paused until/, read["error"])
      assert_equal 503, last_response.status
      assert_equal 1_800_000_000, @db[:gh_pollers].where(name: Busyyaks::GithubPollers::NAME).get(:paused_until)
      before = @gh.counted
      assert_match(/polling paused until/, read["error"])
      assert_equal before, @gh.counted, "nothing is asked while paused"
    end
  end

  # The comment exactly as the preview writes it for PR files with hostile names: the fixture (frontend/src/lib/fixtures) is
  # what lib/prReview.ts makes (prReview.test.ts holds it to the byte), rendered here by the board's own renderer.
  def test_hostile_file_names_stay_code_in_the_comment_the_preview_writes
    md = File.read(File.expand_path("../../frontend/src/lib/fixtures/pr_review_comment.md", __dir__))
    html = Busyyaks::Markdown.card(md)
    refute_match(/<h\d|<img|<a [^>]*evil/, html)
    assert_equal 4, html.scan('<pre lang="diff">').size, html
    assert_includes html, "<code>a\\u{a}\\u{a}# Injected\\u{a}\\u{a}b:1</code>"
    raw = md.gsub("\\u{a}", "\n") # the control: the same name with its line breaks is a heading of the operator's comment
    assert_match(/<h1/, Busyyaks::Markdown.card(raw))
  end

  def test_a_signed_out_reader_gets_401
    post "/logout"
    assert_equal "not signed in", read["error"]
    assert_equal 401, last_response.status
  end
end
