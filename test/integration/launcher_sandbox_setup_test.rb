# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/launcher_case"

# launch.sandbox turned on from the web on the real bin/launcher, with a stub coi, incus and id: `check`
# runs the host checks and names the launchers coi refuses, `install_profile` copies the example profile (never over a
# different one), `enable` re-checks and rewrites config/busyyaks.yml's one sandbox line, then the launcher exits for
# systemd to start it on the new config. Nothing turns it off from here. The checks themselves: test/unit/sandbox_setup_test.rb.
class LauncherSandboxSetupTest < Minitest::Test
  include LauncherCase

  FORM = { "incus_project" => "agents", "profile" => "busyyaks" }.freeze
  BOX = FORM.merge("kind" => "coi", "coi" => "coi", "incus" => "incus").freeze
  HEALTHY = { "status" => "healthy", "checks" => { "nft" => { "name" => "nft", "status" => "ok", "message" => "ok" } } }.freeze

  def setup
    super
    @health = File.join(@base, "health.json")
    File.write(@health, JSON.generate(HEALTHY))
    @health_exit = File.join(@base, "health.exit")
    File.write(@health_exit, "0")
    stub("coi", <<~SH)
      case "$1 $2" in
        "version ") echo "Coi (Code on Incus) v0.18.0" ;;
        "profile info") printf '[container]\\nimage = "coi-default"\\n' ;;
        "validate profile") echo '{"valid": true, "errors": []}' ;;
        "health --format") [ -p #{@base}/gate ] && { touch #{@base}/started; cat #{@base}/gate >/dev/null; }
          cat #{@health}; exit "$(cat #{@health_exit})" ;;
        *) echo "unexpected coi $*" >&2; exit 9 ;;
      esac
    SH
    stub("incus", <<~SH)
      case "$*" in
        version) printf 'Client version: 7.7\\nServer version: 7.7\\n' ;;
        "project show agents") echo "name: agents" ;;
        "--project agents image info coi-default") echo "Fingerprint: abc" ;;
        *) echo "Error: not found" >&2; exit 1 ;;
      esac
    SH
    stub("id", %(echo "you incus-admin"))
  end

  def config_file = File.join(@co, "config/busyyaks.yml")
  def profile = File.join(@home, ".coi/profiles/busyyaks/config.toml")
  def example = File.read(File.join(ROOT, "deploy/coi/profile.example.toml"))
  def settings = { "id" => 1, "doc" => AGENTS }
  def sandbox(step, **extra)
    ask({ "op" => "sandbox", "step" => step, "sandbox" => FORM, "settings" => settings }.merge(extra.transform_keys(&:to_s)))
  end
  def checks(plan) = plan["checks"].to_h { |c| [c["key"], c] }

  def test_status_says_what_runs_and_what_the_file_holds
    r = ask("op" => "sandbox", "step" => "status")
    assert r["ok"], r.inspect
    assert_nil r["current"]
    assert_equal({ "sandbox" => nil, "error" => nil }, r["file"])
    assert_equal "deploy/coi/profile.example.toml", r["source"]
  end

  def test_a_check_without_the_profile_is_not_ready_and_names_the_refused_launchers
    r = sandbox("check")
    assert r["ok"], r.inspect
    plan = r["plan"]
    refute plan["ready"]
    c = checks(plan)
    assert c.values_at("coi", "incus", "group", "project", "image").all? { _1["ok"] }, plan["checks"].inspect
    assert c["profile"]["installable"]
    refute c["health"]["ok"]
    # the suite's localclaude is a via_shell launcher: refused in a box, with the types that name it
    refused = plan["impact"]["refused"]
    assert_equal ["localclaude"], refused.map { _1["key"] }
    assert_includes refused[0]["types"].map { _1["key"] }, "lead"
    assert_equal [], plan["impact"]["blocked_types"]
    assert_equal plan, ask("op" => "sandbox", "step" => "status")["check"]
  end

  def test_install_copies_the_example_profile_then_every_check_passes
    r = sandbox("install_profile")
    assert r["ok"], r.inspect
    assert_equal "installed", r["installed"]
    assert_equal example, File.read(profile)
    assert r["plan"]["ready"], r["plan"]["checks"].inspect
    assert_equal "present", sandbox("install_profile")["installed"]
  end

  def test_install_never_overwrites_a_different_profile
    FileUtils.mkdir_p(File.dirname(profile))
    File.write(profile, "# mine\n")
    r = sandbox("install_profile")
    assert_equal [false, 422], r.values_at("ok", "status")
    assert_match(/exists and differs/, r["error"])
    assert_equal "# mine\n", File.read(profile)
  end

  def test_enable_refuses_a_stale_plan_and_a_failing_check_leaving_the_config_as_it_was
    before = File.read(config_file)
    plan = sandbox("install_profile")["plan"]
    r = sandbox("enable", plan_id: "0" * 16)
    assert_equal [false, 409], r.values_at("ok", "status")
    assert_match(/check again/, r["error"])

    File.write(@health_exit, "2")
    File.write(@health, JSON.generate("status" => "unhealthy",
                                      "checks" => { "nft" => { "status" => "failed", "message" => "nft not installed" } }))
    failing = sandbox("check")["plan"]
    refute failing["ready"]
    r = sandbox("enable", plan_id: failing["plan_id"])
    assert_equal [false, 422], r.values_at("ok", "status")
    assert_match(/health failed/, r["error"])
    assert_equal before, File.read(config_file)
    refute_equal plan["plan_id"], failing["plan_id"]
  end

  def test_enable_rewrites_the_sandbox_line_and_the_launcher_restarts_on_it
    plan = sandbox("install_profile")["plan"]
    r = sandbox("enable", plan_id: plan["plan_id"])
    assert r["ok"], r.inspect
    assert_equal BOX, YAML.safe_load_file(config_file).dig("launch", "sandbox")
    assert_nil YAML.safe_load_file(r["state"]["backup"]).dig("launch", "sandbox")
    Wait.for(-> { "the launcher to exit for its restart: #{File.read(@log)}" }, seconds: BOOT_SECONDS, every: 0.1) do
      Process.waitpid(@pid, Process::WNOHANG)
    end
    @pid = nil
    assert_includes File.read(@log), "launch.sandbox enabled"
    start # what systemd does
    s = ask("op" => "sandbox", "step" => "status")
    assert_equal BOX, s["current"]
    assert_equal "enabled", s["enable"]["state"]
    again = sandbox("enable", plan_id: plan["plan_id"])
    assert_equal [false, 409], again.values_at("ok", "status")
    assert_match(/already on/, again["error"])
  end

  def test_one_check_at_a_time
    assert sandbox("install_profile")["ok"]
    gate = File.join(@base, "gate")
    File.mkfifo(gate)
    first = Thread.new { sandbox("check") }
    started = File.join(@base, "started")
    Wait.for(-> { "the first check's coi health: #{File.read(@log)}" }, seconds: 30) { File.exist?(started) }
    r = sandbox("check")
    assert_equal 409, r["status"], r.inspect
    assert_match(/already running/, r["error"])
    File.open(gate, "w") { |f| f.puts("go") }
    assert first.value["ok"], first.value.inspect
  end

  def test_nothing_turns_it_off_from_here
    r = ask("op" => "sandbox", "step" => "disable")
    assert_equal [false, 400], r.values_at("ok", "status")
    assert_match(/host-only/, r["error"])
  end

  # the web never chooses a program the launcher executes: a coi path in the request is refused before anything runs
  def test_a_program_path_in_the_request_is_refused_and_nothing_runs
    planted = File.join(@base, "planted")
    FileUtils.mkdir_p(File.join(planted, "bin"))
    marker = File.join(@base, "ran")
    File.write(File.join(planted, "bin/coi"), "#!/bin/sh\ntouch #{marker}\n")
    File.chmod(0o755, File.join(planted, "bin/coi"))
    r = ask("op" => "sandbox", "step" => "check", "settings" => settings,
            "sandbox" => FORM.merge("coi" => File.join(planted, "bin/coi")))
    assert_equal [false, 422], r.values_at("ok", "status")
    assert_match(/not set from the web/, r["error"])
    refute File.exist?(marker)
  end

  def test_a_bad_form_is_refused_naming_the_key
    r = ask("op" => "sandbox", "step" => "check", "sandbox" => FORM.except("profile"), "settings" => settings)
    assert_equal [false, 422], r.values_at("ok", "status")
    assert_match(/profile is required/, r["error"])
  end
end
