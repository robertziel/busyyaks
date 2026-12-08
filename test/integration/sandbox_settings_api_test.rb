# frozen_string_literal: true

require "test_helper"
require "rack/test"
require "socket"
require "json"

# GET / POST /api/settings/sandbox over HTTP: signed in + CSRF, the request checked before it reaches the
# launcher, the current agent settings revision handed with a check (the impact), the launcher's answer and status
# relayed, a launcher down is 503, and no step turns the sandbox off. What the launcher does with it:
# test/integration/launcher_sandbox_setup_test.rb.
class SandboxSettingsApiTest < Minitest::Test
  include DBReset
  include Rack::Test::Methods
  include HanamiApp
  include SignIn

  SOCK = ENV.fetch("LAUNCHER_SOCKET")
  FORM = { "incus_project" => "default", "profile" => "busyyaks" }.freeze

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
    post "/api/settings/sandbox", JSON.generate(body), "CONTENT_TYPE" => "application/json",
                                                       "HTTP_ACCEPT" => "application/json", "HTTP_X_CSRF_TOKEN" => csrf.to_s
    [last_response.status, JSON.parse(last_response.body)]
  end

  def test_status_relays_the_launcher_without_the_settings
    fake_launcher({ ok: true, current: nil, file: { sandbox: nil, error: nil } })
    get "/api/settings/sandbox", {}, "HTTP_ACCEPT" => "application/json"
    assert_equal 200, last_response.status
    assert_equal({ "current" => nil, "file" => { "sandbox" => nil, "error" => nil } }, JSON.parse(last_response.body))
    assert_equal({ "op" => "sandbox", "step" => "status", "sandbox" => nil, "settings" => nil, "plan_id" => nil },
                 @requests.last)
  end

  def test_a_check_carries_the_current_agent_settings_revision
    fake_launcher({ ok: true, plan: { ready: false } })
    status, body = post_json({ step: "check", sandbox: FORM })
    assert_equal [200, { "plan" => { "ready" => false } }], [status, body]
    req = @requests.last
    assert_equal %w[sandbox check], req.values_at("op", "step")
    assert_equal FORM, req["sandbox"]
    rev = Busyyaks::AgentSettings.current(Busyyaks::Kanban.db)
    assert_equal rev[:id], req.dig("settings", "id")
    assert_equal rev[:doc]["launchers"].map { _1["key"] }, req.dig("settings", "doc", "launchers").map { _1["key"] }
  end

  def test_a_refusal_keeps_its_status_and_a_bad_request_never_reaches_the_launcher
    fake_launcher({ ok: false, status: 422, error: "not enabled: health failed" })
    assert_equal [422, { "error" => "not enabled: health failed" }],
                 post_json({ step: "enable", sandbox: FORM, plan_id: "abc" })
    assert_equal 400, post_json({ step: "disable", sandbox: FORM })[0]
    assert_match(/host-only/, post_json({ step: "disable", sandbox: FORM })[1]["error"])
    assert_equal 400, post_json({ step: "status", sandbox: FORM })[0]
    assert_equal 400, post_json({ step: "enable", sandbox: FORM })[0], "enable needs the plan id"
    assert_equal 400, post_json({ step: "check", sandbox: "coi" })[0]
    assert_equal 1, @requests.size
    assert_equal 403, post_json({ step: "check", sandbox: FORM }, csrf: "wrong")[0]
  end

  def test_an_old_launcher_is_told_to_restart_and_one_down_is_503
    fake_launcher({ ok: false, error: "unknown op" })
    get "/api/settings/sandbox", {}, "HTTP_ACCEPT" => "application/json"
    assert_equal 503, last_response.status
    assert_match(/restart it/, JSON.parse(last_response.body)["error"])
    @server.close
    @thread.kill
    File.unlink(SOCK)
    get "/api/settings/sandbox", {}, "HTTP_ACCEPT" => "application/json"
    assert_equal 503, last_response.status
  end
end
