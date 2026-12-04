# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "json"
require "openssl"
require_relative "../../lib/busyyaks/github_app"

# A GitHub App's tokens, minted by bin/launcher (github_bots): the app's JWT (RS256, ≤ 10 min), a 1-hour installation
# token for ONE repo with the bot's permissions, and an issue comment as the bot. A fake HTTP: nothing leaves the test.
class GithubAppTest < Minitest::Test
  A = Busyyaks::GithubApp
  KEY = OpenSSL::PKey::RSA.new(2048)
  NOW = 1_800_000_000

  class FakeHttp
    attr_reader :calls

    def initialize(answers) = (@answers = answers) && (@calls = [])

    def call(method, url, headers, body)
      @calls << [method, url, headers, body && JSON.parse(body)]
      @answers.fetch([method, url])
    end
  end

  def setup = @tmp = Dir.mktmpdir("github-app")
  def teardown = FileUtils.rm_rf(@tmp)

  def key_file(mode = 0o600)
    path = File.join(@tmp, "app.pem")
    File.write(path, KEY.to_pem)
    File.chmod(mode, path)
    path
  end

  def answers(token_status: 201)
    { ["GET", "https://api.github.com/repos/acme/shop/installation"] => [200, JSON.generate("id" => 77)],
      ["POST", "https://api.github.com/app/installations/77/access_tokens"] =>
        [token_status,
JSON.generate(token_status == 201 ? { "token" => "ghs_x",
"expires_at" => "2027-01-15T09:00:00Z", } : { "message" => "Resource not accessible by integration" }),],
      ["POST", "https://api.github.com/repos/acme/shop/issues/7/comments"] => [201, JSON.generate("id" => 1)],
      ["GET", "https://api.github.com/users/busyyaks-coder%5Bbot%5D"] => [200, JSON.generate("id" => 501)], }
  end

  def client(http) = A::Client.new(app_id: 11, key: A.key!(key_file), http: http, now: -> { NOW })

  # base64url, padding restored (no base64 gem: test/unit/github_app_test.rb runs on each distro's packaged Ruby)
  def unb64(s) = s.tr("-_", "+/").ljust((s.size + 3) / 4 * 4, "=").unpack1("m0")

  def test_the_jwt_is_rs256_signed_by_the_app_for_under_ten_minutes
    head, body, sig = A.jwt(app_id: 11, key: KEY, now: NOW).split(".")
    assert_equal({ "alg" => "RS256", "typ" => "JWT" }, JSON.parse(unb64(head)))
    claims = JSON.parse(unb64(body))
    assert_equal({ "iat" => NOW - 60, "exp" => NOW + 540, "iss" => "11" }, claims)
    assert KEY.public_key.verify("SHA256", unb64(sig), "#{head}.#{body}")
  end

  def test_a_repo_token_is_one_repos_with_the_bots_permissions
    http = FakeHttp.new(answers)
    tok = client(http).repo_token("acme/shop", permissions: A::CODER)
    assert_equal({ token: "ghs_x", expires_at: "2027-01-15T09:00:00Z" }, tok)
    get, post = http.calls
    assert_match(/\ABearer [\w-]+\.[\w-]+\.[\w-]+\z/, get[2]["Authorization"])
    assert_equal({ "repositories" => ["shop"], "permissions" => A::CODER }, post[3])
  end

  def test_a_refused_token_names_githubs_reason
    e = assert_raises(A::Error) { client(FakeHttp.new(answers(token_status: 403))).repo_token("acme/shop", permissions: A::CODER) }
    assert_equal "GitHub 403 on POST /app/installations/77/access_tokens: Resource not accessible by integration", e.message
  end

  def test_a_comment_is_posted_with_the_installation_token
    http = FakeHttp.new(answers)
    client(http).comment("acme/shop", 7, "on the board", token: "ghs_x")
    method, url, headers, body = http.calls.last
    assert_equal ["POST", "https://api.github.com/repos/acme/shop/issues/7/comments", "token ghs_x"],
                 [method, url, headers["Authorization"]]
    assert_equal({ "body" => "on the board" }, body)
  end

  def test_a_bots_user_id_is_read_with_the_token
    http = FakeHttp.new(answers)
    assert_equal 501, client(http).user_id("busyyaks-coder[bot]", token: "ghs_x")
    assert_equal "token ghs_x", http.calls.last[2]["Authorization"]
    assert_raises(A::Error) { client(http).user_id("../x", token: "ghs_x") }
  end

  def test_the_reviewer_can_never_change_code
    assert_equal "read", A::REVIEWER.fetch("contents")
    assert_equal "write", A::CODER.fetch("contents")
  end

  def test_a_key_others_can_read_or_that_is_no_key_is_refused
    assert_match(/mode 644/, assert_raises(A::Error) { A.key!(key_file(0o644)) }.message)
    File.write(path = File.join(@tmp, "x.pem"), "nope")
    File.chmod(0o600, path)
    assert_match(/not an RSA private key/, assert_raises(A::Error) { A.key!(path) }.message)
    assert_match(/cannot be read/, assert_raises(A::Error) { A.key!(File.join(@tmp, "missing.pem")) }.message)
  end

  def test_a_repo_name_that_is_not_owner_name_is_refused
    assert_raises(A::Error) { client(FakeHttp.new({})).repo_token("../x", permissions: A::CODER) }
  end
end
