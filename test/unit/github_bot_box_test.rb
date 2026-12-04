# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "json"
require_relative "../../lib/busyyaks/github_bots"
require_relative "../../lib/busyyaks/github_bot_box"

# bin/launcher's side of a bot session (github_bots): the token it mints for ONE repo goes into the session's stage as
# files (0600, replaced whole), a record says which bot / repo / expiry, and the refresh re-mints before the hour ends.
class GithubBotBoxTest < Minitest::Test
  B = Busyyaks::GithubBots
  CFG = { "repos" => ["acme/shop"],
          "coder" => { "app_id" => 11, "private_key" => "/k/c.pem", "slug" => "busyyaks-coder", "label" => "busyyaks",
                       "types" => %w[worker], },
          "reviewer" => { "app_id" => 22, "private_key" => "/k/r.pem", "slug" => "busyyaks-reviewer", "column" => "gh-review",
                          "type" => "gh-reviewer", }, }.freeze
  HOUR = 3600
  NOW = 1_800_000_000

  class FakeClient
    attr_reader :minted

    def initialize(expires_in: HOUR, refuse: nil)
      @minted = []
      @expires_in = expires_in
      @refuse = refuse
    end

    def repo_token(repo, permissions:)
      raise Busyyaks::GithubApp::Error, @refuse if @refuse

      @minted << [repo, permissions]
      { token: "ghs_#{@minted.size}", expires_at: Time.at(NOW + @expires_in).utc.iso8601 }
    end

    def user_id(login, token:) = login.start_with?("busyyaks-coder") && token.start_with?("ghs_") ? 501 : 502
  end

  def setup
    @stage = Dir.mktmpdir("bot-stage")
    @coder = FakeClient.new
    @reviewer = FakeClient.new
    @now = NOW
    @box = box
  end

  def box(coder: @coder) = Busyyaks::GithubBotBox.new(bots: B.parse!(CFG), clients: { coder: coder, reviewer: @reviewer },
                                                      now: -> { @now })

  def teardown = FileUtils.rm_rf(@stage)

  def creds(name) = File.join(@stage, "github", name)

  def test_a_coder_session_on_a_bot_repo_gets_the_coders_files
    env = @box.issue!(stage: @stage, type: "worker", repo: "Acme/Shop")
    assert_equal({ "GH_CONFIG_DIR" => File.join(@stage, "github"), "GIT_CONFIG_GLOBAL" => creds("gitconfig") }, env)
    assert_equal [["acme/shop", Busyyaks::GithubApp::CODER]], @coder.minted
    assert_includes File.read(creds("git-credential")), "ghs_1"
    assert_includes File.read(creds("gitconfig")), "501+busyyaks-coder[bot]@users.noreply.github.com"
    %w[hosts.yml git-credential gitconfig].each { assert_equal 0o600, File.stat(creds(_1)).mode & 0o777 }
    assert_equal 0o700, File.stat(creds("")).mode & 0o777
  end

  def test_a_reviewer_session_gets_the_reviewers_read_only_token
    @box.issue!(stage: @stage, type: "gh-reviewer", repo: "acme/shop")
    assert_equal [["acme/shop", Busyyaks::GithubApp::REVIEWER]], @reviewer.minted
    assert_empty @coder.minted
  end

  def test_no_bot_type_or_no_bot_repo_gets_nothing
    assert_equal({}, @box.issue!(stage: @stage, type: "qa", repo: "acme/shop"))
    assert_equal({}, @box.issue!(stage: @stage, type: "worker", repo: "acme/other"))
    assert_equal({}, @box.issue!(stage: @stage, type: "worker", repo: nil))
    refute File.exist?(creds(""))
  end

  def test_the_refresh_re_mints_only_a_token_near_its_end
    @box.issue!(stage: @stage, type: "worker", repo: "acme/shop")
    @now = NOW + HOUR - Busyyaks::GithubBotBox::MARGIN - 1
    assert_nil @box.refresh!(@stage)
    @now = NOW + HOUR - Busyyaks::GithubBotBox::MARGIN + 1
    assert_equal "busyyaks-coder[bot] acme/shop", @box.refresh!(@stage)
    assert_equal 2, @coder.minted.size
    assert_includes File.read(creds("hosts.yml")), "ghs_2"
  end

  def test_a_stage_with_no_bot_is_never_refreshed
    assert_nil @box.refresh!(@stage)
  end

  def test_a_refused_mint_refuses_and_leaves_no_files
    refusing = box(coder: FakeClient.new(refuse: "GitHub 404 on GET /repos/acme/shop/installation"))
    e = assert_raises(Busyyaks::GithubBotBox::Refused) { refusing.issue!(stage: @stage, type: "worker", repo: "acme/shop") }
    assert_equal "busyyaks-coder[bot] has no token for acme/shop: GitHub 404 on GET /repos/acme/shop/installation " \
                 "(is the App installed on the repo?)", e.message
    refute File.exist?(creds(""))
  end
end
