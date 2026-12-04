# frozen_string_literal: true

require "test_helper"
require "rack/test"
require "socket"
require "json"

# GET / POST /api/settings/install over HTTP (Settings → Install, card 777): signed in + CSRF, the request checked
# before it reaches the launcher, the launcher's answer and status relayed, a launcher down is 503. What the launcher
# does with it: test/integration/launcher_install_settings_test.rb.
class InstallSettingsApiTest < Minitest::Test
  include DBReset
  include Rack::Test::Methods
  include HanamiApp
  include SignIn

  SOCK = ENV.fetch("LAUNCHER_SOCKET")

  def setup
    super
    assert_equal 200, sign_in
    get "/"
    @csrf = last_response.body[/name="csrf-token" content="([^"]+)"/, 1]
  end

  def teardown
    @server&.close
    @thread&.kill
    File.unlink(SOCK) if File.socket?(SOCK)
    super
  end

  # a fake bin/launcher answering every request with `answer`, recording what it was asked
  def fake_launcher(answer)
    File.unlink(SOCK) if File.socket?(SOCK)
    @requests = []
    @server = UNIXServer.new(SOCK)
    @thread = Thread.new do
      loop do
        c = @server.accept
        @requests << JSON.parse(c.gets)
        c.puts JSON.generate(answer)
        c.close
      end
    rescue IOError, Errno::EBADF
      nil
    end
  end

  def post_json(body, csrf: @csrf)
    post "/api/settings/install", JSON.generate(body), "CONTENT_TYPE" => "application/json",
                                                       "HTTP_ACCEPT" => "application/json", "HTTP_X_CSRF_TOKEN" => csrf.to_s
    [last_response.status, JSON.parse(last_response.body)]
  end

  def test_show_and_plan_relay_the_launcher
    fake_launcher({ ok: true, fields: [{ key: "TZ", value: "UTC" }], groups: ["general"] })
    get "/api/settings/install", {}, "HTTP_ACCEPT" => "application/json"
    assert_equal [200, ["general"]], [last_response.status, JSON.parse(last_response.body)["groups"]]
    status, = post_json({ step: "plan", changes: { "TZ" => "Europe/Warsaw" }, rotate: ["MCP_TOKEN"] })
    assert_equal 200, status
    assert_equal({ "op" => "install_settings", "step" => "plan", "changes" => { "TZ" => "Europe/Warsaw" },
                   "rotate" => ["MCP_TOKEN"], "clear" => [], "plan_id" => nil, }, @requests.last)
  end

  def test_a_refusal_keeps_its_status_and_a_bad_request_never_reaches_the_launcher
    fake_launcher({ ok: false, status: 422, error: "WEB_HOST_PORT and MCP_HOST_PORT must differ" })
    assert_equal [422, { "error" => "WEB_HOST_PORT and MCP_HOST_PORT must differ" }],
                 post_json({ step: "plan", changes: { "WEB_HOST_PORT" => "8081" } })
    assert_equal 400, post_json({ step: "show" })[0]
    assert_equal 400, post_json({ step: "apply", changes: { "TZ" => "UTC" } })[0], "apply needs the plan id"
    assert_equal 400, post_json({ step: "plan", changes: ["TZ"] })[0]
    assert_equal 400, post_json({ step: "plan", rotate: "MCP_TOKEN" })[0]
    assert_equal 1, @requests.size
    assert_equal 403, post_json({ step: "plan" }, csrf: "wrong")[0]
  end

  def test_a_launcher_down_is_503
    File.unlink(SOCK) if File.socket?(SOCK)
    get "/api/settings/install", {}, "HTTP_ACCEPT" => "application/json"
    assert_equal 503, last_response.status
  end
end
