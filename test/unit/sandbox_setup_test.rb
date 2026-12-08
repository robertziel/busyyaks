# frozen_string_literal: true

require "minitest/autorun"
require "minitest/mock"
require "tmpdir"
require "fileutils"
require "json"
require "yaml"
require_relative "../../lib/busyyaks/sandbox_setup"

# Turning launch.sandbox on from the web: the host checks bin/launcher runs before it, the impact on the
# configured launchers, the profile install and the one-line config rewrite. Pure Ruby on a fake runner: every program
# answers what the test scripts, nothing is spawned.
class SandboxSetupTest < Minitest::Test
  S = Busyyaks::SandboxSetup
  FORM = { "incus_project" => "agents", "profile" => "busyyaks" }.freeze
  HEALTHY = JSON.generate("status" => "healthy", "checks" => { "nft" => { "status" => "ok", "message" => "nft 1.0" } })

  def setup
    @tmp = Dir.mktmpdir("sandbox-setup")
    @home = File.join(@tmp, "home")
    FileUtils.mkdir_p(@home)
    @source = File.join(@tmp, "profile.example.toml")
    File.write(@source, %(inherits = "default"\n[container]\npersistent = false\n))
    @calls = []
    @answers = all_ok
  end

  def teardown = FileUtils.rm_rf(@tmp)

  # argv (joined) → [output, exit code | nil = killed at the deadline]; :missing = the program cannot be spawned
  def all_ok
    {
      "coi version" => ["Coi (Code on Incus) v0.18.0\nhttps://github.com/coipond/coi\n", 0],
      "incus version" => ["Client version: 7.7\nServer version: 7.7\n", 0],
      "id -Gn" => ["alice incus-admin\n", 0],
      "incus project show agents" => ["name: agents\n", 0],
      "coi profile info busyyaks" => [%(Profile: busyyaks\n\n[container]\nimage = "coi-default"\n\n[tool]\nname = "claude"\n),
0,],
      "coi profile info default" => [%(Profile: default\n\n[container]\nimage = "coi-default"\n), 0],
      "incus --project agents image info coi-default" => ["Fingerprint: abc\n", 0],
      "coi validate profile #{profile_file} --format json" => [JSON.generate("valid" => true, "errors" => []), 0],
      "coi health --format json --profile busyyaks" => [HEALTHY, 0],
    }
  end

  def profile_file = File.join(@home, ".coi/profiles/busyyaks/config.toml")

  def install_profile(text = File.read(@source))
    FileUtils.mkdir_p(File.dirname(profile_file))
    File.write(profile_file, text)
  end

  def runner
    lambda do |env, argv, timeout_s:, **|
      @calls << [env, argv, timeout_s]
      a = @answers.fetch(argv.join(" ")) { raise "unexpected run: #{argv.join(' ')}" }
      raise Errno::ENOENT, argv.first if a == :missing

      a
    end
  end

  def checks(form = FORM)
    S.checks(S.form!(form), run: runner, home: @home, source: @source)
  end

  def by_key(list) = list.to_h { |c| [c[:key], c] }

  def test_every_check_passes_on_a_ready_host
    install_profile
    list = checks
    assert_equal %w[coi incus group project image profile health], list.map { _1[:key] }
    assert list.all? { _1[:ok] }, list.inspect
    assert_equal "v0.18.0", by_key(list)["coi"][:detail]
    assert list.all? { _1[:fix].nil? }
  end

  def test_programs_run_with_only_path_and_home_and_a_deadline
    install_profile
    checks
    @calls.each do |env, _argv, timeout_s|
      assert_equal %w[HOME PATH], env.keys.sort
      assert_equal @home, env["HOME"]
      assert_operator timeout_s, :>, 0
    end
    assert_equal S::HEALTH_TIMEOUT_S, @calls.find { _2.include?("health") }[2]
  end

  def test_no_coi_fails_every_check_that_needs_it_with_the_reason_never_assumed
    install_profile
    @answers["coi version"] = :missing
    c = by_key(checks)
    refute c["coi"][:ok]
    assert_match(/not found/, c["coi"][:detail])
    assert_match(%r{github.com/coipond/coi}, c["coi"][:fix])
    %w[image profile health].each do |k|
      refute c[k][:ok], k
      assert_match(/needs coi/, c[k][:detail], k)
    end
    assert c["incus"][:ok]
    assert c["project"][:ok]
  end

  def test_a_user_outside_incus_admin_fails_with_the_usermod_fix
    install_profile
    @answers["id -Gn"] = ["alice docker\n", 0]
    c = by_key(checks)
    refute c["group"][:ok]
    assert_match(/not in incus-admin/, c["group"][:detail])
    assert_match(/usermod -aG incus-admin/, c["group"][:fix])
  end

  def test_no_image_fails_with_coi_build
    install_profile
    @answers["incus --project agents image info coi-default"] = ["Error: Image \"coi-default\" not found\n", 1]
    c = by_key(checks)
    refute c["image"][:ok]
    assert_match(/coi-default/, c["image"][:detail])
    assert_equal "coi build", c["image"][:fix]
  end

  def test_no_profile_is_installable_and_the_image_is_read_from_what_it_will_inherit
    c = by_key(checks)
    refute c["profile"][:ok]
    assert c["profile"][:installable]
    assert_match(/not installed/, c["profile"][:detail])
    assert_includes c["profile"][:fix], profile_file
    assert c["image"][:ok], c["image"].inspect
    assert_match(/default/, c["image"][:detail])
    refute c["health"][:ok]
    assert_match(/needs the profile/, c["health"][:detail])
  end

  def test_an_invalid_profile_fails_with_coi_s_errors
    install_profile("nonsense = 1\n")
    @answers["coi validate profile #{profile_file} --format json"] =
      [JSON.generate("valid" => false, "errors" => [{ "path" => "/network/mode", "message" => "must be one of" }]), 1]
    c = by_key(checks)
    refute c["profile"][:ok]
    refute c["profile"][:installable]
    assert_match(%r{/network/mode: must be one of}, c["profile"][:detail])
  end

  def test_unhealthy_lists_each_failed_check_degraded_passes_with_its_warnings
    install_profile
    bad = { "status" => "unhealthy", "checks" => {
      "nft" => { "status" => "failed", "message" => "nft not installed — install with: sudo apt install nftables" },
      "monitoring_configuration" => { "status" => "warning", "message" => "Security monitoring is disabled" },
    }, }
    @answers["coi health --format json --profile busyyaks"] = [JSON.generate(bad), 2]
    c = by_key(checks)
    refute c["health"][:ok]
    assert_match(/nft: nft not installed — install with: sudo apt install nftables/, c["health"][:detail])
    assert_equal "coi health --fix --dry-run --profile busyyaks", c["health"][:fix]

    degraded = bad.merge("status" => "degraded", "checks" => bad["checks"].slice("monitoring_configuration"))
    @answers["coi health --format json --profile busyyaks"] = [JSON.generate(degraded), 1]
    c = by_key(checks)
    assert c["health"][:ok]
    assert_match(/warning: monitoring_configuration: Security monitoring is disabled/, c["health"][:detail])
  end

  def test_a_health_run_killed_at_the_deadline_or_not_json_is_a_failure
    install_profile
    @answers["coi health --format json --profile busyyaks"] = ["", nil]
    c = by_key(checks)
    refute c["health"][:ok]
    assert_match(/no answer in #{S::HEALTH_TIMEOUT_S} s/, c["health"][:detail])

    @answers["coi health --format json --profile busyyaks"] = ["panic: oops", 2]
    refute by_key(checks)["health"][:ok]
    assert_match(/not JSON/, by_key(checks)["health"][:detail])
  end

  def test_a_missing_incus_project_fails_with_its_create_command
    install_profile
    @answers["incus project show agents"] = ["Error: Project not found\n", 1]
    c = by_key(checks)
    refute c["project"][:ok]
    assert_match(/incus project create agents/, c["project"][:fix])
  end

  def test_the_form_needs_every_key_and_valid_values_nothing_defaulted
    %w[incus_project profile].each do |k|
      e = assert_raises(S::Invalid) { S.form!(FORM.except(k)) }
      assert_match(/#{k}/, e.message)
    end
    assert_raises(S::Invalid) { S.form!(FORM.merge("profile" => "../x")) }
    assert_raises(S::Invalid) { S.form!(FORM.merge("kind" => "coi")) }
    assert_raises(S::Invalid) { S.form!("nope") }
    assert_equal "agents", S.form!(FORM).project
  end

  # the web never names a program the launcher runs: a request carrying coi / incus is refused, whatever its value
  def test_the_programs_never_come_from_the_request
    %w[coi incus].each do |k|
      ["/tmp/x/#{k}", k].each do |v|
        e = assert_raises(S::Invalid) { S.form!(FORM.merge(k => v)) }
        assert_match(/not set from the web/, e.message)
      end
    end
    box = S.form!(FORM)
    assert_equal %w[coi incus], [box.coi, box.incus]
  end

  DOC = {
    "launchers" => [
      { "key" => "claude", "label" => "claude", "kind" => "claude_code", "via_shell" => false },
      { "key" => "my_claude_function", "label" => "my function", "kind" => "claude_code", "via_shell" => true },
      { "key" => "hermes", "label" => "Hermes", "kind" => "hermes", "via_shell" => false },
    ],
    "agent_types" => [
      { "key" => "lead", "label" => "Team lead", "launchers" => %w[my_claude_function claude] },
      { "key" => "worker", "label" => "Worker", "launchers" => %w[hermes] },
    ],
  }.freeze

  def test_the_impact_names_each_refused_launcher_and_the_types_left_without_one
    im = S.impact(S.form!(FORM), DOC)
    assert_equal %w[my_claude_function hermes], im[:refused].map { _1[:key] }
    assert_match(/via_shell/, im[:refused][0][:reason])
    assert_equal ["lead"], im[:refused][0][:types].map { _1[:key] }
    assert_match(/hermes sessions cannot run/, im[:refused][1][:reason])
    assert_equal [{ key: "worker", label: "Worker" }], im[:blocked_types]
  end

  def test_install_copies_the_example_and_refuses_a_different_file
    assert_equal :installed, S.install_profile!(S.form!(FORM), home: @home, source: @source)
    assert_equal File.read(@source), File.read(profile_file)
    assert_equal 0o600, File.stat(profile_file).mode & 0o777
    assert_equal 0o700, File.stat(File.dirname(profile_file)).mode & 0o777
    assert_equal :present, S.install_profile!(S.form!(FORM), home: @home, source: @source)
    File.write(profile_file, "# mine\n")
    e = assert_raises(S::Invalid) { S.install_profile!(S.form!(FORM), home: @home, source: @source) }
    assert_match(/exists and differs/, e.message)
    assert_equal "# mine\n", File.read(profile_file)
  end

  YML = <<~YAML
    # the deployment
    roots: [{ path: /projects, prefix: "" }]
    launch:
      trusted_paths: []
      # where each session runs
      sandbox: null   # host
      scopes: null
    github_bots: null
  YAML

  def test_enable_rewrites_only_the_sandbox_line_and_keeps_the_rest
    out = S.enable_text(YML, S.form!(FORM))
    assert_equal YML.lines.reject { _1.include?("sandbox:") }, out.lines.reject { _1.include?("sandbox:") }
    assert_includes out, %(  sandbox: { kind: coi, coi: "coi", incus: "incus", incus_project: "agents", profile: "busyyaks" }\n)
    assert_equal FORM.merge("kind" => "coi", "coi" => "coi", "incus" => "incus"), YAML.safe_load(out).dig("launch", "sandbox")
  end

  def test_enable_refuses_a_sandbox_already_set_or_missing
    on = S.enable_text(YML, S.form!(FORM))
    e = assert_raises(S::Invalid) { S.enable_text(on, S.form!(FORM)) }
    assert_match(/already set/, e.message)
    e = assert_raises(S::Invalid) { S.enable_text(YML.sub(/^  sandbox:.*\n/, ""), S.form!(FORM)) }
    assert_match(/no launch.sandbox line/, e.message)
    block = YML.sub("sandbox: null   # host", "sandbox:\n    kind: coi")
    assert_raises(S::Invalid) { S.enable_text(block, S.form!(FORM)) }
  end

  def test_enable_writes_in_place_with_a_backup
    path = File.join(@tmp, "busyyaks.yml")
    File.write(path, YML)
    inode = File.stat(path).ino
    backup = S.enable!(path, S.form!(FORM), backup: File.join(@tmp, "busyyaks.yml.bak"))
    assert_equal YML, File.read(backup)
    assert_equal 0o600, File.stat(backup).mode & 0o777
    assert_equal inode, File.stat(path).ino # a single-file bind mount (the web's :ro config) sees the new text
    assert_equal "coi", YAML.safe_load_file(path).dig("launch", "sandbox", "kind")
  end

  def test_a_rewrite_that_changes_more_than_the_sandbox_is_refused
    coi = S.form!(FORM)
    out = S.enable_text(YML, coi)
    S.verify!(YML, out, coi)
    e = assert_raises(S::Invalid) { S.verify!(YML, out.sub("github_bots: null", "github_bots: []"), coi) }
    assert_match(/changed more than launch.sandbox/, e.message)
  end

  def test_a_failed_write_puts_the_old_text_back
    path = File.join(@tmp, "busyyaks.yml")
    File.write(path, YML)
    real = S.method(:rewrite!)
    calls = 0
    failing = lambda do |file, text|
      calls += 1
      raise Errno::ENOSPC if calls == 1

      real.call(file, text)
    end
    e = S.stub(:rewrite!, failing) do
      assert_raises(S::Invalid) { S.enable!(path, S.form!(FORM), backup: File.join(@tmp, "busyyaks.yml.bak")) }
    end
    assert_match(/old text put back, a copy at .*busyyaks.yml.bak/, e.message)
    assert_equal YML, File.read(path)
  end

  def test_the_plan_id_follows_the_form_the_results_and_the_impact
    install_profile
    a = S.plan_id(FORM, checks, S.impact(S.form!(FORM), DOC))
    assert_equal a, S.plan_id(FORM, checks, S.impact(S.form!(FORM), DOC))
    refute_equal a, S.plan_id(FORM.merge("profile" => "other"), checks, S.impact(S.form!(FORM), DOC))
    @answers["incus project show agents"] = ["", 1]
    refute_equal a, S.plan_id(FORM, checks, S.impact(S.form!(FORM), DOC))
  end
end
