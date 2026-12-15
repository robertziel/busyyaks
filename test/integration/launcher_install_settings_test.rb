# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/wait"
require "tmpdir"
require "fileutils"
require "socket"
require "json"
require "etc"
require "yaml"
require_relative "../support/host_program"

# bin/launcher's install_settings op (Settings → Install, card 777), the launcher itself run as a process in a sandbox
# checkout with a stub `docker`: show lists every .env key (a secret only as a hint), plan checks the changes, apply
# rewrites .env (a rotated secret generated there), runs compose and exits so systemd starts it on the new .env — or,
# compose failing, puts the old .env back and records why. The schema's own rules: test/unit/install_settings_test.rb.
class LauncherInstallSettingsTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  BOOT_SECONDS = 60
  COPY = %w[docker-compose.yml bin/launcher lib/busyyaks vendor/agents_kanban/ruby/lib config/engines.yml
            config/harnesses.yml].freeze
  INVOCATIONS = YAML.safe_load_file(File.expand_path("../fixtures/busyyaks.yml", __dir__)).dig("launch", "commands")
  SECRET = "s" * 128

  def setup
    @base = File.realpath(Dir.mktmpdir("launcher-install", Etc.getpwuid(Process.uid).dir))
    @co = File.join(@base, "checkout")
    @bin = File.join(@base, "bin")
    FileUtils.mkdir_p([File.join(@base, "projects"), @bin, File.join(@co, "config"), File.join(@base, "sessions")])
    COPY.each do |f|
      FileUtils.mkdir_p(File.dirname(File.join(@co, f)))
      FileUtils.cp_r(File.join(ROOT, f), File.join(@co, f))
    end
    FileUtils.cp(File.join(ROOT, "test/fixtures/kanban.yml"), File.join(@co, "config/kanban.yml"))
    write_config
    File.write(File.join(@base, "git-ignore"), "")
    values = { "PROJECTS_ROOT" => File.join(@base, "projects"), "LAUNCHER_RUN_DIR" => File.join(@base, "run"),
               "LAUNCHER_STATE_DIR" => File.join(@base, "state"), "CLAUDE_SESSIONS_DIR" => File.join(@base, "sessions"),
               "GIT_EXCLUDES_FILE" => File.join(@base, "git-ignore"), "SESSION_SECRET" => SECRET,
               "MCP_TOKEN" => "m" * 64, "MCP_REPORT_TOKEN" => "r" * 64, "MCP_BOARD_TOKEN" => "b" * 64, }
    @env = File.read(File.join(ROOT, ".env.example")).lines.map do |l|
      k = l[/\A([A-Z_]+)=/, 1]
      k && values.key?(k) ? "#{k}=#{values[k]}\n" : l
    end.join
    File.write(env_path, @env)
    File.chmod(0o600, env_path)
    stub("tmux", "exit 1")
    docker(0)
    start
  end

  def teardown
    if @pid && !Process.waitpid(@pid, Process::WNOHANG)
      Process.kill("TERM", @pid)
      Process.wait(@pid)
    end
    FileUtils.rm_rf(@base)
  end

  def env_path = File.join(@co, ".env")

  def write_config
    File.write(File.join(@co, "config/busyyaks.yml"), YAML.dump(
      "roots" => [{ "path" => "/projects", "prefix" => "" }], "search_depth" => 2,
      "owner_remotes" => ["github.com/you/"], "author_emails" => ["you@example.com"], "window_days" => 7,
      "reap_protect" => [], "auth" => { "provider" => "none" }, "agents" => { "collector" => "none" },
      "terminal" => { "public_host" => "deny", "max_open" => 4 }, "github_hook" => "none", "github_bots" => nil,
      "ci" => { "max_pending_minutes" => 60 },
      "skills" => { "max_bytes" => 65_536, "max_start_bytes" => 32_768, "project" => "allow", "local_dir" => nil },
      "updates" => { "remote" => "origin", "branch" => "main", "tags" => "v*", "channel" => "tags", "check_minutes" => 60 },
      "mcp_calls" => { "retention_days" => 30 },
      "usage" => { "retention_days" => 30 },
      "launch" => { "trusted_paths" => [], "commands" => INVOCATIONS, "start_seconds" => 30, "tmux" => "tmux",
                    "scopes" => nil, "sandbox" => nil, }
    ))
  end

  def stub(name, body)
    File.write(File.join(@bin, name), "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, File.join(@bin, name))
  end

  # the stub docker: its argv + the WEB_HOST_PORT .env holds when it runs, one line per run; exits `code`
  def docker(code)
    stub("docker", "echo \"$* | $(grep ^WEB_HOST_PORT= #{env_path})\" >> #{File.join(@base, 'docker.log')}; " \
                   "echo compose said no; exit #{code}")
  end

  def docker_runs
    File.exist?(File.join(@base, "docker.log")) ? File.readlines(File.join(@base, "docker.log"), chomp: true) : []
  end

  def start
    @log = File.join(@base, "launcher.log")
    env = { "PATH" => "#{@bin}:/usr/local/bin:/usr/bin:/bin", "HOME" => @base }
    @pid = Process.spawn(*HostProgram.command(env, @co, "launcher", base: @base), %i[out err] => [@log, "w"])
    sock = File.join(@base, "run/launcher.sock")
    Wait.for(-> { "the launcher's socket: #{File.read(@log)}" }, seconds: BOOT_SECONDS, every: 0.1) do
      flunk "the launcher exited: #{File.read(@log)}" if Process.waitpid(@pid, Process::WNOHANG)
      File.socket?(sock) && (UNIXSocket.open(sock) { true } rescue false)
    end
  end

  def ask(req)
    UNIXSocket.open(File.join(@base, "run/launcher.sock")) do |s|
      s.puts(JSON.generate(req))
      Wait.readable(s, -> { "the launcher's answer: #{File.read(@log)}" }, seconds: 60)
      JSON.parse(s.gets)
    end
  end

  def plan(**req) = ask(op: "install_settings", step: "plan", **req)
  def state = JSON.parse(File.read(File.join(@base, "state/install-settings.json")))

  def exited
    Wait.for(-> { "the launcher's exit: #{File.read(@log)}" }, seconds: 60, every: 0.1) do
      Process.waitpid(@pid, Process::WNOHANG)
    end
    @pid = nil
  end

  def test_show_lists_every_key_and_hides_the_secrets
    res = ask(op: "install_settings", step: "show")
    assert res["ok"], res.inspect
    by = res["fields"].to_h { [_1["key"], _1] }
    assert_equal %w[8080 yes], by["WEB_HOST_PORT"].values_at("value", "edit")
    assert_equal [nil, "set · 128 chars", "rotate"], by["SESSION_SECRET"].values_at("value", "hint", "edit")
    assert_equal [false, nil], res.values_at("applying", "last")
    refute_includes JSON.generate(res), SECRET
  end

  def test_apply_rewrites_env_rotates_a_secret_runs_compose_and_restarts
    res = plan(changes: { "WEB_HOST_PORT" => "9090" }, rotate: ["MCP_TOKEN"])
    assert res["ok"], res.inspect
    pl = res["plan"]
    assert_equal [{ "key" => "WEB_HOST_PORT", "from" => "8080", "to" => "9090" }], pl["changes"]
    res = ask(op: "install_settings", step: "apply", changes: { "WEB_HOST_PORT" => "9090" }, rotate: ["MCP_TOKEN"],
              plan_id: pl["plan_id"])
    assert res["ok"], res.inspect
    refute_includes JSON.generate(res), "m" * 64
    exited
    after = File.read(env_path)
    assert_includes after, "WEB_HOST_PORT=9090\n"
    token = after[/^MCP_TOKEN=(\h+)$/, 1]
    assert_match(/\A\h{64}\z/, token)
    refute_equal "m" * 64, token
    assert_equal 0o600, File.stat(env_path).mode & 0o777
    assert_equal ["compose --project-directory #{@co} up -d --wait --no-build web mcp scanner github notifier writer | " \
                  "WEB_HOST_PORT=9090"], docker_runs
    assert_equal %w[done new], state.values_at("state", "env")
    assert_equal "WEB_HOST_PORT, MCP_TOKEN (rotated)", state["what"]
    assert_nil state["backup"], "the old .env (the old token in it) is removed once compose ran"
    assert_empty Dir.glob(File.join(@base, "state/env.bak-install-*"))
    refute_includes File.read(File.join(@base, "state/install-settings.json")), token, "the record holds no value"
    refute_includes File.read(@log), token, "the log holds no value"
  end

  def test_a_stale_plan_or_a_refused_value_changes_nothing
    pl = plan(changes: { "TZ" => "Europe/Warsaw" })["plan"]
    stale = ask(op: "install_settings", step: "apply", changes: { "TZ" => "Europe/Paris" }, plan_id: pl["plan_id"])
    assert_equal [false, 409], stale.values_at("ok", "status")
    bad = plan(changes: { "WEB_HOST_PORT" => "8081" })
    assert_equal [false, 422, "WEB_HOST_PORT and MCP_HOST_PORT must differ"], bad.values_at("ok", "status", "error")
    run = plan(changes: { "LAUNCHER_RUN_DIR" => File.join(@base, "elsewhere") })
    assert_equal [false, 422], run.values_at("ok", "status")
    assert_match(/LAUNCHER_RUN_DIR is not changed here/, run["error"])
    refute File.exist?(File.join(@base, "elsewhere")), "a plan creates nothing"
    zone = plan(changes: { "TZ" => "UTCEurope/Warsaw" })
    assert_equal [false, 422, "TZ UTCEurope/Warsaw is not a timezone (/usr/share/zoneinfo)"],
                 zone.values_at("ok", "status", "error")
    assert_equal @env, File.read(env_path)
    assert_empty docker_runs
  end

  def test_a_failed_compose_puts_the_old_env_back_and_says_why
    docker(1)
    pl = plan(changes: { "WEB_HOST_PORT" => "9090" })["plan"]
    assert ask(op: "install_settings", step: "apply", changes: { "WEB_HOST_PORT" => "9090" }, plan_id: pl["plan_id"])["ok"]
    Wait.for(-> { "the failure record: #{File.read(@log)}" }, seconds: 60, every: 0.1) do
      File.exist?(File.join(@base, "state/install-settings.json")) && state["state"] == "failed"
    end
    assert_equal @env, File.read(env_path)
    assert_equal ["restored", false], state.values_at("env", "rolled_back")
    assert_equal @env, File.read(state["backup"]), "a failed apply keeps its backup"
    assert_match(/compose up exit 1: compose said no/, state["error"])
    assert_equal ["WEB_HOST_PORT=9090", "WEB_HOST_PORT=8080"], docker_runs.map { _1.split(" | ").last }
    res = ask(op: "install_settings", step: "show")
    assert_equal [false, "failed"], [res["applying"], res.dig("last", "state")]
  end
end
