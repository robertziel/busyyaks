# frozen_string_literal: true

require "test_helper"
require "rack/test"

# GET / POST /api/projects/*slug/models over HTTP: signed in + CSRF, the API's statuses (200 · 404 · 409 ·
# 422), the saving user recorded as the revision's author.
class ProjectModelsApiTest < Minitest::Test
  include DBReset
  include Rack::Test::Methods
  include HanamiApp
  include SignIn
  include HanamiDb

  PATH = "/api/projects/o-r/models"

  def setup
    super
    db[:projects].insert(slug: "o-r", path: "/projects/o-r", remote: "git@github.com:o/o-r.git",
                         pr_remote: "git@github.com:o/o-r.git", own: true, commits_window: 0, mine_window: 0,
                         dirty: 0, scanned_at: 0)
    assert_equal 200, sign_in
    get "/"
    @csrf = last_response.body[SignIn::CSRF, 1]
  end

  def post_json(path, body, csrf: @csrf)
    post path, JSON.generate(body), "CONTENT_TYPE" => "application/json", "HTTP_ACCEPT" => "application/json",
                                    "HTTP_X_CSRF_TOKEN" => csrf.to_s
    [last_response.status, JSON.parse(last_response.body)]
  end

  def read(path = PATH)
    get path, {}, "HTTP_ACCEPT" => "application/json"
    [last_response.status, JSON.parse(last_response.body)]
  end

  def test_show_and_save_over_http
    status, body = read
    assert_equal [200, nil], [status, body["revision"]]
    assert_equal({ "fullclaude" => "opus", "localclaude" => "gw-large" }, body.dig("global", "types", "worker"))
    doc = { "types" => { "worker" => { "fullclaude" => "sonnet" } }, "subagents" => {} }
    status, saved = post_json(PATH, { base: nil, doc: doc })
    assert_equal 200, status, saved.inspect
    assert_equal [doc, "owner@example.com"], [saved["overrides"], saved.dig("revision", "author")]
    assert_equal doc, read[1]["overrides"]
  end

  def test_refusals_over_http
    assert_equal 404, read("/api/projects/nope/models")[0]
    assert_equal 404, post_json("/api/projects/nope/models", { base: nil, doc: {} })[0]
    status, refused = post_json(PATH, { base: nil, doc: { "types" => { "ghost" => { "fullclaude" => "opus" } } } })
    assert_equal 422, status
    assert_match(/no such agent type/, refused["error"])
    assert_equal 200, post_json(PATH, { base: nil, doc: { "types" => {}, "subagents" => {} } })[0]
    assert_equal 409, post_json(PATH, { base: nil, doc: { "types" => {}, "subagents" => {} } })[0], "a stale base"
    assert_equal 403, post_json(PATH, { base: nil, doc: {} }, csrf: "nope")[0]
  end
end
