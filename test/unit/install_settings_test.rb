# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/busyyaks/install_settings"
require_relative "../../lib/busyyaks/env_file"
require "json"

# Settings → Install (card 777): the schema of every .env key, the plan (each value, the cross-checks, the plan id) and
# the rewrite bin/launcher applies. The launcher's op: test/integration/launcher_install_settings_test.rb.
class InstallSettingsTest < Minitest::Test
  S = Busyyaks::InstallSettings
  ROOT = File.expand_path("../..", __dir__)
  EXAMPLE = File.read(File.join(ROOT, ".env.example"))

  def env_text = EXAMPLE.gsub(/^SESSION_SECRET=$/, "SESSION_SECRET=#{'s' * 128}").gsub(/^MCP_TOKEN=$/, "MCP_TOKEN=#{'m' * 64}")

  def env = Busyyaks::EnvFile.parse(env_text, path: ".env")

  def plan(changes = {}, rotate: [], clear: [], auth_none: true, hook_none: true, checks: {})
    S.plan(env, env_text, changes: changes, rotate: rotate, clear: clear, auth_none: auth_none,
                          github_hook_none: hook_none, checks: checks)
  end

  # refused(why, "KEY" => "value", rotate: […], …): string keys are the changes, symbol keys plan's options
  def refused(why, changes = {}, **kw)
    changes = changes.merge(kw.reject { |k, _| k.is_a?(Symbol) })
    opts = kw.select { |k, _| k.is_a?(Symbol) }
    e = assert_raises(S::Invalid, changes.inspect) { plan(changes, **opts) }
    assert_includes e.message, why
  end

  # one definition per key: every key .env.example ships is on the page except the tests' / CI's own
  def test_every_env_key_is_a_field
    keys = Busyyaks::EnvFile.parse(EXAMPLE,
path: ".env.example").keys - %w[TEST_WORKERS CI_GITHUB_READ_TOKEN CI_GITHUB_CACHE_DIR]
    assert_equal keys.sort, S::FIELDS.map(&:key).sort
    S::FIELDS.each { |fd| assert_includes S::GROUPS, fd.group }
  end

  # a secret is never shown: only its hint (length + last 4); a read-only key says how it changes instead
  def test_show_hides_secrets_and_says_why_a_key_is_fixed
    by = S.show(env)[:fields].to_h { [_1[:key], _1] }
    assert_equal [nil, "set · 128 chars", "rotate"], by["SESSION_SECRET"].values_at(:value, :hint, :edit)
    assert_equal [nil, nil, false], by["MCP_REPORT_TOKEN"].values_at(:value, :hint, :set)
    assert_equal ["8080", "yes", nil], by["WEB_HOST_PORT"].values_at(:value, :edit, :reason)
    assert_equal "no", by["PROJECTS_ROOT"][:edit]
    assert_match(/Hello screen/, by["PROJECTS_ROOT"][:reason])
    assert_nil by["POSTGRES_PASSWORD"][:value], "a read-only secret is hidden too"
    refute_includes JSON.generate(S.show(env)), "s" * 128
  end

  def test_a_plan_lists_the_changes_and_binds_to_the_env_bytes
    pl = plan({ "WEB_HOST_PORT" => "9090", "TZ" => "Europe/Warsaw", "MCP_HOST_PORT" => "8081" }, rotate: ["MCP_TOKEN"])
    assert_equal [{ key: "WEB_HOST_PORT", from: "8080", to: "9090" }, { key: "TZ", from: "UTC", to: "Europe/Warsaw" }],
                 pl[:changes], "an unchanged value is no change"
    assert_equal ["MCP_TOKEN"], pl[:rotate]
    assert_match(/\A\h{16}\z/, pl[:plan_id])
    again = S.plan(env, "#{env_text}# edited\n", changes: { "WEB_HOST_PORT" => "9090", "TZ" => "Europe/Warsaw" },
                                                  rotate: ["MCP_TOKEN"], clear: [], auth_none: true, github_hook_none: true)
    refute_equal pl[:plan_id], again[:plan_id], "an .env changed since the plan → another id"
  end

  def test_each_value_is_checked_against_its_kind
    refused("must be a whole number 1..65535", "WEB_HOST_PORT" => "0")
    refused("must be a whole number 1..65535", "WEB_HOST_PORT" => "80a")
    refused("must be one of true, false", "SESSION_COOKIE_SECURE" => "yes")
    refused("must be an IANA timezone", "TZ" => "../etc")
    refused("must be a docker memory size", "SERVICE_MEM_LIMIT" => "2GB")
    refused("may not hold a space", "ATTACHMENT_TYPES" => "image/png, text/plain")
    refused("may not hold a space", "TZ" => "UTC$X")
    refused("must be an http(s) URL holding {id}", "CLAUDE_SESSION_URL" => "https://claude.ai/code/")
    refused("must be an absolute path", "TLS_CERT_PATH" => "cert.pem")
    refused("may not hold a control character", "TLS_CERT_PATH" => "/a\u0000b")
    refused("is empty", "TZ" => "")
    refused("must be a lowercase host name", "PUBLIC_HOST" => "Example.COM", auth_none: false)
    plan({ "PUBLIC_HOST" => "" }, rotate: ["MCP_TOKEN"]) # blank allowed: off
  end

  def test_a_fixed_key_or_an_unknown_one_is_refused
    refused("is not changed here: changed from the Hello screen", "PROJECTS_ROOT" => "/x")
    refused("is not changed here: use Rotate", "SESSION_SECRET" => "mine")
    refused("is not changed here: loopback only", "MCP_HOST" => "0.0.0.0")
    %w[LAUNCHER_RUN_DIR GIT_EXCLUDES_FILE CLAUDE_SESSIONS_DIR].each do |k|
      refused("#{k} is not changed here: a host path mounted into the stack", k => "/home/x/.ssh/id_ed25519")
    end
    refused("is not changed here: switching the database is a copy", "DATABASE_ADAPTER" => "postgresql")
    refused("NOPE is not a setting of this install", "NOPE" => "1")
    refused("POSTGRES_PASSWORD is not a secret to rotate", rotate: ["POSTGRES_PASSWORD"])
    refused("MCP_TOKEN cannot be emptied", clear: ["MCP_TOKEN"])
    refused("nothing to change", "WEB_HOST_PORT" => "8080")
  end

  def test_the_cross_checks
    refused("WEB_HOST_PORT and MCP_HOST_PORT must differ", "WEB_HOST_PORT" => "8081")
    refused("HANAMI_MIN_THREADS must not exceed HANAMI_MAX_THREADS", "HANAMI_MIN_THREADS" => "9")
    refused("must be below SERVICE_MEM_LIMIT (1g = 1073741824 bytes)", "SERVICE_MEM_LIMIT" => "1g")
    refused("PUBLIC_HOST needs an auth provider", "PUBLIC_HOST" => "busyyaks.example.com")
    plan({ "PUBLIC_HOST" => "busyyaks.example.com" }, auth_none: false)
    refused("GITHUB_WEBHOOK_SECRET is needed while github_hook is on", { "TZ" => "Europe/Warsaw" }, hook_none: false)
    plan({}, rotate: ["GITHUB_WEBHOOK_SECRET"], hook_none: false)
    refused("GITHUB_WEBHOOK_SECRET must be empty while github_hook is none", rotate: ["GITHUB_WEBHOOK_SECRET"])
  end

  # a host check the launcher hands in runs only for a key the plan changes
  def test_host_checks_run_for_changed_keys_only
    seen = []
    check = ->(v) { seen << v; raise S::Invalid, "TZ #{v} is no zone" if v == "Mars/Olympus" }
    plan({ "WEB_HOST_PORT" => "9090" }, checks: { "TZ" => check })
    assert_empty seen
    refused("TZ Mars/Olympus is no zone", { "TZ" => "Mars/Olympus" }, checks: { "TZ" => check })
  end

  # the rewrite: the plan's values in, every other line byte for byte, rotated secrets generated at apply, a missing
  # line appended; the summary names keys only
  def test_rewrite_keeps_every_other_line_and_generates_rotated_secrets
    pl = plan({ "WEB_HOST_PORT" => "9090", "CLAUDE_SESSION_URL" => "https://example.org/s/{id}" }, rotate: ["MCP_TOKEN"])
    out = S.rewrite_env(env_text, pl, generate: ->(n) { "g" * (n * 2) })
    after = Busyyaks::EnvFile.parse(out, path: ".env")
    assert_equal ["9090", "https://example.org/s/{id}", "g" * 64],
after.values_at("WEB_HOST_PORT", "CLAUDE_SESSION_URL", "MCP_TOKEN")
    assert_equal env_text.lines.size, out.lines.size
    assert_equal env_text.lines.reject { _1.start_with?("WEB_HOST_PORT=", "CLAUDE_SESSION_URL=", "MCP_TOKEN=") },
                 out.lines.reject { _1.start_with?("WEB_HOST_PORT=", "CLAUDE_SESSION_URL=", "MCP_TOKEN=") }
    assert_equal "WEB_HOST_PORT, CLAUDE_SESSION_URL, MCP_TOKEN (rotated)", S.summary(pl)
    short = env_text.lines.reject { _1.start_with?("FRPC_SUBDOMAIN=") }.join
    pl = S.plan(Busyyaks::EnvFile.parse(short, path: ".env"), short, changes: { "FRPC_SUBDOMAIN" => "yaks" }, rotate: [],
                                                                       clear: [], auth_none: true, github_hook_none: true)
    assert_equal "FRPC_SUBDOMAIN=yaks\n", S.rewrite_env(short, pl).lines.last
  end

  def test_an_unfinished_record_is_interrupted_never_done
    rec = { "state" => "applying", "what" => "TZ" }
    assert_equal %w[interrupted unknown], S.settled(rec, running: false).values_at("state", "env")
    assert_equal rec, S.settled(rec, running: true)
    assert_nil S.settled(nil, running: false)
  end
end
