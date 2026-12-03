# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "busyyaks/codex_board"

# Codex as a board agent (card 747): the per-launch overlay CODEX_HOME around the staged skills (the operator's own
# home linked, config.toml copied, Codex's daemon state left out), the board's MCP flags, the token read by the launch
# shell, and the proof the running codex has all of it. The operator's Codex home here is a fake in a tmp dir.
class CodexBoardTest < Minitest::Test
  X = Busyyaks::CodexBoard
  URL = "http://127.0.0.1:8081/mcp"
  TOKEN = "secret-board-token-0123456789"

  def setup
    @tmp = Dir.mktmpdir("codex")
    @user = File.join(@tmp, "home/.codex")
    FileUtils.mkdir_p(File.join(@user, "sessions"))
    File.write(File.join(@user, "auth.json"), "{}")
    File.write(File.join(@user, "history.jsonl"), "")
    File.write(File.join(@user, "config.toml"), "model = \"o3\"\n")
    %w[app-server-control app-server-daemon .tmp packages].each { |d| FileUtils.mkdir_p(File.join(@user, d)) }
    FileUtils.mkdir_p(File.join(@user, "skills/mine"))
    FileUtils.mkdir_p(File.join(@user, "skills/busyyaks-session-aaaaaaaaaaaa")) # a clash with the stage's: the stage wins
    @stage = File.join(@tmp, "stage/by_s1")
    # the stage's skills are written first (Skills.stage!), then the overlay is built around them
    FileUtils.mkdir_p(File.join(@stage, "codex-home/skills/busyyaks-session-aaaaaaaaaaaa"))
  end

  def teardown
    FileUtils.rm_rf(@tmp)
  end

  def test_the_overlay_links_the_operators_home_and_copies_its_config
    env = X.stage!(@stage, { url: URL, token: TOKEN }, user_home: @user)
    home = File.join(@stage, "codex-home")
    assert_equal({ "CODEX_HOME" => home }, env)
    assert_equal 0o700, File.stat(home).mode & 0o777
    %w[auth.json history.jsonl sessions].each do |n|
      assert_equal File.join(@user, n), File.readlink(File.join(home, n)), n
    end
    cfg = File.join(home, "config.toml")
    refute File.symlink?(cfg), "copied: Codex writes into it on every run"
    assert_equal ["model = \"o3\"\n", 0o600], [File.read(cfg), File.stat(cfg).mode & 0o777]
    %w[app-server-control app-server-daemon .tmp packages].each do |n|
      refute File.exist?(File.join(home, n)), "#{n}: Codex's daemon state is its own in the overlay"
    end
    skills = File.join(home, "skills")
    refute File.symlink?(skills)
    assert_equal File.join(@user, "skills/mine"), File.readlink(File.join(skills, "mine"))
    refute File.symlink?(File.join(skills, "busyyaks-session-aaaaaaaaaaaa")), "the staged skill is never replaced"
    token = File.join(@stage, "codex/token")
    assert_equal [TOKEN, 0o600, 0o700], [File.read(token), File.stat(token).mode & 0o777,
                                         File.stat(File.dirname(token)).mode & 0o777,]
    Dir.glob(File.join(home, "**/*"), File::FNM_DOTMATCH).each do |f|
      next if File.symlink?(f) || File.directory?(f)

      refute_includes File.read(f), TOKEN, "#{f}: the token is only in its own file"
    end
  end

  def test_an_operator_home_without_skills_gets_the_stages_alone
    FileUtils.rm_rf(File.join(@user, "skills"))
    X.stage!(@stage, { url: URL, token: TOKEN }, user_home: @user)
    assert_equal ["busyyaks-session-aaaaaaaaaaaa"], Dir.children(File.join(@stage, "codex-home/skills"))
  end

  def test_the_operators_codex_home
    assert_equal @user, X.user_home!({ "HOME" => File.join(@tmp, "home") })
    other = File.join(@tmp, "other")
    FileUtils.mkdir_p(other)
    assert_equal other, X.user_home!({ "HOME" => File.join(@tmp, "home"), "CODEX_HOME" => other })
    assert_equal @user, X.user_home!({ "HOME" => File.join(@tmp, "home"), "CODEX_HOME" => "" })
    e = assert_raises(X::Invalid) { X.user_home!({ "HOME" => File.join(@tmp, "nobody") }) }
    assert_equal "the Codex home #{File.join(@tmp, 'nobody/.codex')} does not exist: start codex once and log in", e.message
  end

  def test_flags_carry_the_url_and_the_token_variables_name_never_the_token
    base = ["-c", "mcp_servers.busyyaks.url=\"#{URL}\"",
            "-c", "mcp_servers.busyyaks.bearer_token_env_var=\"BUSYYAKS_MCP_TOKEN\"",
            # the board's tools before the first turn and without a prompt per call (measured in the lab)
            "-c", "mcp_servers.busyyaks.required=true",
            "-c", "mcp_servers.busyyaks.default_tools_approval_mode=\"approve\"",]
    assert_equal base, X.flags(url: URL, dir: "/p/app", trusted: false)
    assert_equal base + ["-c", "projects={\"/p/app\"={trust_level=\"trusted\"}}"],
                 X.flags(url: URL, dir: "/p/app", trusted: true)
    # a dir with a quote stays one TOML string
    assert_equal "projects={\"/p/a\\\"b\"={trust_level=\"trusted\"}}", X.flags(url: URL, dir: "/p/a\"b", trusted: true).last
  end

  def test_the_shell_prefix_reads_the_token_from_its_file
    assert_equal "BUSYYAKS_MCP_TOKEN=\"$(cat /s/codex/token)\"", X.shell_prefix("/s")
    assert_equal "BUSYYAKS_MCP_TOKEN=\"$(cat /s\\ x/codex/token)\"", X.shell_prefix("/s x")
  end

  def test_refusal_needs_the_overlay_the_token_and_the_board_flag
    env = { "CODEX_HOME" => "/s/codex-home", "BUSYYAKS_MCP_TOKEN" => TOKEN }
    argv = ["codex", "-c", "mcp_servers.busyyaks.url=\"#{URL}\"", "-c", "x=1", "$busyyaks-session-aaaaaaaaaaaa hi"]
    assert_nil X.refusal(env, argv, "/s", url: URL)
    reasons = [
      X.refusal(env.except("CODEX_HOME"), argv, "/s", url: URL),
      X.refusal(env.merge("CODEX_HOME" => "/h/.codex"), argv, "/s", url: URL),
      X.refusal(env.except("BUSYYAKS_MCP_TOKEN"), argv, "/s", url: URL),
      X.refusal(env.merge("BUSYYAKS_MCP_TOKEN" => ""), argv, "/s", url: URL),
      X.refusal(env, ["codex", "mcp_servers.busyyaks.url=\"#{URL}\""], "/s", url: URL),
      X.refusal(env, argv, "/s", url: "http://other/mcp"),
    ]
    assert_equal "its codex runs without this launch's CODEX_HOME (/s/codex-home): it has no skills", reasons[0]
    assert_equal reasons[0], reasons[1]
    assert_equal "its codex runs without BUSYYAKS_MCP_TOKEN: the board's MCP cannot sign in", reasons[2]
    assert_equal reasons[2], reasons[3]
    assert_equal "its codex runs without the board's MCP (-c mcp_servers.busyyaks.url=\"#{URL}\")", reasons[4]
    assert_match(%r{-c mcp_servers.busyyaks.url="http://other/mcp"}, reasons[5])
    reasons.each { |r| refute_includes r, TOKEN }
  end
end
