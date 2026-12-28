# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "json"
require "digest"
require_relative "../../lib/busyyaks/sandbox"

# config/busyyaks.yml launch.sandbox: where a launched session runs — on the host (null) or in its own coi system
# container (kind: coi). Pure Ruby: what bin/launcher and bin/sandbox-run build, checked without Incus.
class SandboxTest < Minitest::Test
  S = Busyyaks::Sandbox
  CFG = { "kind" => "coi", "coi" => "coi", "incus" => "incus", "incus_project" => "default",
          "profile" => "busyyaks", }.freeze
  MCP = { host: "127.0.0.1", port: 8081 }.freeze

  def setup
    @tmp = Dir.mktmpdir("sandbox")
    @stage = File.join(@tmp, "by_app")
    FileUtils.mkdir_p(@stage, mode: 0o700)
  end

  def teardown = FileUtils.rm_rf(@tmp)

  def coi(over = {}) = S.parse!(CFG.merge(over))

  def refused(value)
    e = assert_raises(S::Invalid) { S.parse!(value) }
    e.message
  end

  def test_null_runs_sessions_on_the_host
    assert_nil S.parse!(nil)
  end

  def test_a_coi_sandbox_is_parsed_with_every_key
    box = coi
    assert_equal %w[coi incus default busyyaks], [box.coi, box.incus, box.project, box.profile]
  end

  def test_absolute_programs_are_taken_when_named_as_the_program
    box = coi("coi" => "/opt/coi/bin/coi", "incus" => "/usr/bin/incus")
    assert_equal %w[/opt/coi/bin/coi /usr/bin/incus], [box.coi, box.incus]
  end

  def test_a_missing_or_unknown_key_is_refused_by_name
    assert_match(/launch.sandbox.profile is required/, refused(CFG.except("profile")))
    assert_match(/unknown keys extra/, refused(CFG.merge("extra" => 1)))
  end

  def test_an_unknown_kind_is_refused
    assert_match(/kind must be coi/, refused(CFG.merge("kind" => "bwrap")))
  end

  def test_a_program_that_is_not_the_program_is_refused
    assert_match(/launch.sandbox.coi must be `coi`/, refused(CFG.merge("coi" => "bash")))
    assert_match(/launch.sandbox.coi/, refused(CFG.merge("coi" => "bin/coi")))
    assert_match(/launch.sandbox.incus must be `incus`/, refused(CFG.merge("incus" => "/usr/bin/sh")))
  end

  def test_a_profile_or_project_with_shell_or_path_characters_is_refused
    assert_match(/launch.sandbox.profile/, refused(CFG.merge("profile" => "../x")))
    assert_match(/launch.sandbox.incus_project/, refused(CFG.merge("incus_project" => "a b")))
    assert_match(/launch.sandbox.profile/, refused(CFG.merge("profile" => "")))
  end

  def test_not_a_mapping_is_refused
    assert_match(/null.*or \{kind: coi/, refused("coi"))
  end

  # coi's own naming (internal/session/naming.go, v0.11.1): <COI_CONTAINER_PREFIX><sha256("session-name:<name>")[0,8]>
  # -<slot> — the session's tmux name is coi's session_name, slot 1 always (one container per session)
  def test_the_container_is_named_as_coi_names_a_named_session_on_slot_1
    want = "by-#{Digest::SHA256.hexdigest('session-name:by_app')[0, 8]}-1"
    assert_equal want, coi.container("by_app")
    refute_equal coi.container("by_app"), coi.container("by_app2")
  end

  def test_only_the_kinds_it_can_check_are_supported
    assert_nil coi.refusal("claude_code", via_shell: false)
    assert_match(/hermes sessions cannot run in the coi sandbox yet/, coi.refusal("hermes", via_shell: false))
    assert_match(/agy sessions cannot run in the coi sandbox yet/, coi.refusal("agy", via_shell: false))
  end

  def test_a_shell_function_launcher_is_refused
    assert_match(/via_shell launcher runs a function of the host's shell profile/,
                 coi.refusal("claude_code", via_shell: true))
  end

  def test_the_stage_gets_coi_config_and_the_plan_private_to_the_user
    coi.stage!(@stage, session: "by_app", dir: "/p/app", mcp: MCP)
    toml = File.read(File.join(@stage, S::Coi::CONFIG))
    assert_includes toml, %([container]\nsession_name = "by_app")
    assert_includes toml, %([incus]\nproject = "default")
    assert_includes toml, "preserve_workspace_path = true"
    assert_includes toml, %(host = "#{@stage}"\ncontainer = "#{@stage}"\nreadonly = true)
    assert_includes toml, %([[credentials]]\nbundle = "claude")
    plan = JSON.parse(File.read(File.join(@stage, S::Coi::PLAN)))
    assert_equal({ "sandbox" => CFG, "session" => "by_app", "dir" => "/p/app", "stage" => @stage,
                   "mcp" => { "host" => "127.0.0.1", "port" => 8081 }, "env" => {}, }, plan)
    [S::Coi::CONFIG, S::Coi::PLAN].each { assert_equal 0o600, File.stat(File.join(@stage, _1)).mode & 0o777 }
  end

  def test_a_string_with_quotes_is_escaped_in_the_toml
    assert_includes S::Coi.toml_string(%(a"b\\c\n)), %("a\\"b\\\\c\\n")
  end

  def test_the_plan_reads_back_the_same_sandbox
    coi.stage!(@stage, session: "by_app", dir: "/p/app", mcp: MCP)
    plan = S::Plan.read!(@stage)
    assert_equal coi.to_h, plan.sandbox.to_h
    assert_equal ["by_app", "/p/app", @stage, MCP, {}], [plan.session, plan.dir, plan.stage, plan.mcp, plan.env]
  end

  # a bot session's GitHub files (github_bots): their paths in the stage, handed to the agent through `env` in the box
  def test_the_box_env_is_paths_in_the_stage_and_reaches_the_agent
    env = { "GH_CONFIG_DIR" => "#{@stage}/github", "GIT_CONFIG_GLOBAL" => "#{@stage}/github/gitconfig" }
    coi.stage!(@stage, session: "by_app", dir: "/p/app", mcp: MCP, env: env)
    plan = S::Plan.read!(@stage)
    assert_equal env, plan.env
    assert_equal ["--", "env", "GH_CONFIG_DIR=#{@stage}/github", "GIT_CONFIG_GLOBAL=#{@stage}/github/gitconfig", "claude"],
                 coi.enter("by_app", "/p/app", %w[claude], plan.env).last(5)
  end

  def test_a_box_env_that_is_not_a_stage_path_is_refused
    assert_match(/GH_TOKEN is not handed into the box/,
                 assert_raises(S::Invalid) { S.box_env!({ "GH_TOKEN" => "x" }, @stage) }.message)
    ["/etc/x", "#{@stage}/../x", "#{@stage}/a b"].each do |v|
      assert_raises(S::Invalid) { S.box_env!({ "GH_CONFIG_DIR" => v }, @stage) }
    end
  end

  def test_a_plan_that_is_not_one_is_refused
    File.write(File.join(@stage, S::Coi::PLAN), "{}")
    assert_raises(S::Invalid) { S::Plan.read!(@stage) }
    File.write(File.join(@stage, S::Coi::PLAN), "nope")
    assert_raises(S::Invalid) { S::Plan.read!(@stage) }
  end

  def test_the_pane_runs_sandbox_run_on_the_stage_then_the_agent
    argv = coi.wrap(%w[claude --remote-control by_app], program: %w[/ruby /co/bin/sandbox-run], stage: @stage)
    assert_equal ["/ruby", "/co/bin/sandbox-run", @stage, "--", "claude", "--remote-control", "by_app"], argv
  end

  def test_coi_is_handed_the_stage_config_and_the_container_prefix
    assert_equal({ "COI_CONFIG" => File.join(@stage, "coi.toml"), "COI_CONTAINER_PREFIX" => "by-" }, coi.env(@stage))
  end

  def test_the_holder_runs_the_full_sandbox_around_a_sleep_on_slot_1
    assert_equal %w[coi run --profile busyyaks --workspace /p/app --slot 1 -- sleep infinity], coi.holder("/p/app")
  end

  def test_running_asks_coi_about_the_sessions_container
    assert_equal ["coi", "container", "running", coi.container("by_app")], coi.running("by_app")
  end

  # the board's MCP stays on the host's loopback: an Incus proxy device listens on the container's 127.0.0.1:<port> and
  # connects from the host side, so the stage's mcp.json URL is the same in and out of the box
  def test_the_mcp_device_maps_the_container_loopback_port_to_the_hosts
    want = ["incus", "--project", "default", "config", "device", "add", coi.container("by_app"), "busyyaks-mcp",
            "proxy", "listen=tcp:127.0.0.1:8081", "connect=tcp:127.0.0.1:8081", "bind=container",]
    assert_equal want, coi.device("by_app", MCP)
  end

  def test_the_agent_runs_as_the_code_user_in_the_repo_dir_with_a_tty
    want = ["coi", "container", "exec", "-t", coi.container("by_app"), "--user", "1000", "--group", "1000", "--cwd",
            "/p/app", "--", "claude", "-x",]
    assert_equal want, coi.enter("by_app", "/p/app", %w[claude -x])
  end

  def test_a_container_left_by_a_gone_session_is_stale
    live = coi.container("by_live")
    gone = coi.container("by_gone")
    list = JSON.generate([{ "name" => live }, { "name" => gone }, { "name" => "coi-12345678-1" }])
    assert_equal [gone], coi.stale(list, %w[by_live])
    assert_equal ["coi", "kill", "--force", gone], coi.kill(gone)
  end

  def test_an_unreadable_container_list_is_refused
    assert_raises(S::Invalid) { coi.stale("nope", []) }
    assert_raises(S::Invalid) { coi.stale("{}", []) }
  end
end
