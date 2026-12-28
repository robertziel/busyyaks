# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "json"
require "busyyaks/agy_board"

# Antigravity CLI (`agy`) as a board agent: per-launch overlay HOME with merged `.gemini/config/mcp_config.json` (0600,
# token there only), per-session `--settings` (queue mode, `mcp(busyyaks/*)` allow, folder trust) and the proof the
# running `agy` process has all of it. The operator's HOME here is a fake in a tmp dir.
class AgyBoardTest < Minitest::Test
  A = Busyyaks::AgyBoard
  URL = "http://127.0.0.1:8081/mcp"
  TOKEN = "secret-board-token-0123456789"
  MCP = { url: URL, token: TOKEN }.freeze

  def setup
    @tmp = Dir.mktmpdir("agy")
    @user = File.join(@tmp, "home")
    FileUtils.mkdir_p([File.join(@user, ".gemini/antigravity-cli"), File.join(@user, ".gemini/config/plugins"),
                       File.join(@user, ".ssh"),])
    File.write(File.join(@user, ".bashrc"), "export X=1\n")
    File.write(File.join(@user, ".gemini/config/config.json"), "{}\n")
    File.write(File.join(@user, ".gemini/config/mcp_config.json"),
               JSON.pretty_generate("mcpServers" => { "other" => { "command" => "echo" } }))
    File.write(File.join(@user, ".gemini/antigravity-cli/settings.json"),
               JSON.pretty_generate("colorScheme" => "dark",
                                    "permissions" => { "allow" => ["command(git)"], "deny" => ["command(sudo)"] },
                                    "trustedWorkspaces" => ["/existing/repo"]))
    @stage = File.join(@tmp, "stage/by_s1")
    FileUtils.mkdir_p(@stage)
  end

  def teardown
    FileUtils.rm_rf(@tmp)
  end

  def test_mcp_comes_from_env_with_the_board_token_and_fails_loudly
    env = { "MCP_HOST" => "127.0.0.1", "MCP_HOST_PORT" => "8081", "MCP_TOKEN" => "o" * 32, "MCP_BOARD_TOKEN" => "t" * 32 }
    assert_equal({ url: URL, token: "t" * 32 }, A.mcp!(env))
    e = assert_raises(A::Invalid) { A.mcp!(env.except("MCP_BOARD_TOKEN")) }
    assert_match(/MCP_BOARD_TOKEN missing in \.env/, e.message)
  end

  def test_user_home_requires_existing_antigravity_cli_dir
    assert_equal @user, A.user_home!({ "HOME" => @user })
    e = assert_raises(A::Invalid) { A.user_home!({ "HOME" => File.join(@tmp, "nobody") }) }
    assert_equal "the Antigravity CLI home #{File.join(@tmp, 'nobody/.gemini/antigravity-cli')} does not exist: " \
                 "start agy once and log in", e.message
    assert_raises(A::Invalid) { A.user_home!({}) }
  end

  def test_the_overlay_links_home_merges_mcp_and_writes_session_settings
    env = A.stage!(@stage, MCP, user_home: @user, dir: "/p/app", trusted: true)
    home = A.home(@stage)
    assert_equal({ "HOME" => home }, env)
    assert_equal 0o700, File.stat(home).mode & 0o777
    assert_equal File.join(@user, ".bashrc"), File.readlink(File.join(home, ".bashrc"))
    assert_equal File.join(@user, ".ssh"), File.readlink(File.join(home, ".ssh"))
    assert_equal File.join(@user, ".gemini/antigravity-cli"), File.readlink(File.join(home, ".gemini/antigravity-cli"))
    assert_equal File.join(@user, ".gemini/config/plugins"), File.readlink(File.join(home, ".gemini/config/plugins"))
    assert_equal File.join(@user, ".gemini/config/config.json"), File.readlink(File.join(home, ".gemini/config/config.json"))

    mcp_file = A.mcp_path(@stage)
    refute File.symlink?(mcp_file)
    assert_equal 0o600, File.stat(mcp_file).mode & 0o777
    mcp_doc = JSON.parse(File.read(mcp_file))
    assert_equal({ "command" => "echo" }, mcp_doc.dig("mcpServers", "other"))
    assert_equal({ "serverUrl" => URL, "headers" => { "Authorization" => "Bearer #{TOKEN}" } },
                 mcp_doc.dig("mcpServers", "busyyaks"))
    refute_includes File.read(File.join(@user, ".gemini/config/mcp_config.json")), TOKEN, "user file untouched"

    settings_file = A.settings_path(@stage)
    assert_equal 0o600, File.stat(settings_file).mode & 0o777
    refute_includes File.read(settings_file), TOKEN, "token is only in mcp_config.json"
    settings = JSON.parse(File.read(settings_file))
    assert_equal ["queue", "off", false, "dark"],
                 settings.values_at("queuedMessages", "sharedServer", "agentViewOnStart", "colorScheme")
    assert_equal ["command(git)", "mcp(busyyaks/*)"], settings.dig("permissions", "allow")
    assert_equal ["command(sudo)"], settings.dig("permissions", "deny")
    assert_equal ["/existing/repo", A.skills_root(@stage), "/p/app"], settings["trustedWorkspaces"]
  end

  def test_an_untrusted_repo_is_not_added_to_trusted_workspaces_and_empty_user_files_work
    File.write(File.join(@user, ".gemini/config/mcp_config.json"), "") # agy leaves a 0-byte file by default
    FileUtils.rm_f(File.join(@user, ".gemini/antigravity-cli/settings.json"))
    A.stage!(@stage, MCP, user_home: @user, dir: "/p/untrusted", trusted: false)
    settings = JSON.parse(File.read(A.settings_path(@stage)))
    assert_equal [A.skills_root(@stage)], settings["trustedWorkspaces"]
    assert_equal ["mcp(busyyaks/*)"], settings.dig("permissions", "allow")
    assert_equal ["busyyaks"], JSON.parse(File.read(A.mcp_path(@stage)))["mcpServers"].keys
  end

  def test_an_operator_home_without_gemini_config_dir_still_stages
    FileUtils.rm_rf(File.join(@user, ".gemini/config"))
    A.stage!(@stage, MCP, user_home: @user, dir: "/p/app", trusted: false)
    assert_equal URL, JSON.parse(File.read(A.mcp_path(@stage))).dig("mcpServers", "busyyaks", "serverUrl")
  end

  def test_corrupt_user_json_files_are_refused
    File.write(File.join(@user, ".gemini/config/mcp_config.json"), "{bad")
    assert_match(/is not valid JSON/, assert_raises(A::Invalid) do
      A.stage!(@stage, MCP, user_home: @user, dir: "/p/app", trusted: true)
    end.message)
    File.write(File.join(@user, ".gemini/config/mcp_config.json"), '{"mcpServers":[]}')
    stage2 = File.join(@tmp, "stage/by_s2")
    FileUtils.mkdir_p(stage2)
    assert_match(/mcpServers must be an object/, assert_raises(A::Invalid) do
      A.stage!(stage2, MCP, user_home: @user, dir: "/p/app", trusted: true)
    end.message)
    File.write(File.join(@user, ".gemini/config/mcp_config.json"), "{}")
    File.write(File.join(@user, ".gemini/antigravity-cli/settings.json"), '{"permissions":"bad"}')
    stage3 = File.join(@tmp, "stage/by_s3")
    FileUtils.mkdir_p(stage3)
    assert_match(/permissions must be an object/, assert_raises(A::Invalid) do
      A.stage!(stage3, MCP, user_home: @user, dir: "/p/app", trusted: true)
    end.message)
  end

  def test_flags_carry_no_server_skills_dir_and_settings_never_the_token
    flags = A.flags("/s")
    assert_equal ["--no-server", "--add-dir", "/s/agy-skills", "--settings", "/s/agy/settings.json"], flags
    refute_includes flags.join(" "), TOKEN
  end

  def test_refusal_needs_overlay_home_no_server_add_dir_and_settings
    env = { "HOME" => "/s/agy-home" }
    argv = ["agy", "--no-server", "--add-dir", "/s/agy-skills", "--settings", "/s/agy/settings.json", "-i", "/x hi"]
    assert_nil A.refusal(env, argv, "/s")
    assert_nil A.refusal(env, ["agy", "--no-server", "--add-dir=/s/agy-skills", "--settings=/s/agy/settings.json"], "/s")
    assert_equal "its agy runs without this launch's HOME (/s/agy-home): it has no board MCP",
                 A.refusal({ "HOME" => "/home/you" }, argv, "/s")
    assert_equal "its agy runs without --no-server: it would share another session's server",
                 A.refusal(env, argv - ["--no-server"], "/s")
    assert_equal "its agy runs without its skills: no --add-dir /s/agy-skills",
                 A.refusal(env, ["agy", "--no-server", "--settings", "/s/agy/settings.json"], "/s")
    assert_equal "its agy runs without this launch's settings: no --settings /s/agy/settings.json",
                 A.refusal(env, ["agy", "--no-server", "--add-dir", "/s/agy-skills"], "/s")
  end
end
