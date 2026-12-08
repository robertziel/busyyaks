# frozen_string_literal: true

# Standalone (no test_helper, no app): `yaks sandbox setup | check` in-process against a fake host — every
# program it runs answers from @host (coi, incus, id, curl) and its fixes change @host the way the real ones would.
require "minitest/autorun"
require "minitest/mock"
require "digest"
require "fileutils"
require "json"
require "stringio"
require "tmpdir"
require_relative "../../cli/yaks"

class CliSandboxTest < Minitest::Test
  CLI = Busyyaks::CLI
  ROOT = File.expand_path("../..", __dir__)
  BOX = "  sandbox: { kind: coi, coi: coi, incus: incus, incus_project: agents, profile: busyyaks }\n"
  INSTALLER = "#!/bin/bash\necho the coi installer\n"
  BINARY = "coi release binary\n"
  RELEASE = "https://github.com/coipond/coi/releases/download/v0.18.0/coi-linux-amd64"

  # the host as the checks see it; system() runs a fix and changes it
  class Host
    attr_reader :calls, :state

    def initialize(dir, state)
      @dir = dir # the installer's INSTALL_DIR
      @state = state
      @calls = []
      @cleans = []
      File.write(coi, BINARY) if state[:coi]
    end

    attr_reader :cleans

    def coi = File.join(@dir, "coi")
    def which(name) = name == "coi" && @state[:coi] ? (@state[:earlier_coi] || coi) : nil

    def capture_all(*argv, env: {}, timeout: nil, clean: false)
      @calls << [:capture, argv]
      @cleans << [argv.first, clean]
      _ = [env, timeout]
      answer(argv)
    end

    def system(*argv)
      @calls << [:system, argv]
      case argv
      in ["env", /\AVERSION=/, /\AINSTALL_DIR=/, "bash", _] then install
      in ["incus", "project", "create", *] then @state[:project] = true
      in ["coi", "build"] then @state[:image] = !@state[:build_fails]
      in ["coi", "health", "--fix", *] then @state[:health] = true
      end
      true
    end

    private

    def install
      File.write(coi, @state[:tampered] ? "another build\n" : BINARY)
      @state[:coi] = true
    end

    def answer(argv)
      case argv
      in ["curl", *, RELEASE] then [@state[:release_tampered] ? "a swapped asset\n" : BINARY, "", 0]
      in ["curl", *] then [INSTALLER, "", 0]
      in ["coi", *] unless @state[:coi] then raise CLI::NotFound, "coi not on PATH"
      in ["coi", "version"] then ["Coi (Code on Incus) v0.18.0\n", "", 0]
      in ["incus", "version"] then ["Client version: 7.7\nServer version: 7.7\n", "", 0]
      in ["id", "-Gn"] then [@state[:group] ? "you incus-admin\n" : "you\n", "", 0]
      in ["id", "-nG", _] then [@state[:group_db] ? "you incus-admin\n" : "you\n", "", 0]
      in ["incus", "project", "show", _] then @state[:project] ? ["name: agents\n", "", 0] : ["", "Error: not found", 1]
      in ["coi", "profile", "info", _] then ["[container]\nimage = \"coi-default\"\n", "", 0]
      in ["incus", "--project", _, "image", "info", _] then @state[:image] ? ["Fingerprint: a\n", "", 0] : ["", "nope", 1]
      in ["coi", "validate", "profile", *] then ['{"valid": true, "errors": []}', "", 0]
      in ["coi", "health", *] then health
      end
    end

    def health
      return ['{"status":"healthy","checks":{"nft":{"status":"ok"}}}', "", 0] if @state[:health]

      ['{"status":"unhealthy","checks":{"nft":{"name":"nft","status":"failed","message":"nft not installed"}}}', "", 2]
    end
  end

  def setup
    @home = Dir.mktmpdir("yaks-sandbox")
    @user_home = File.join(@home, "user")
    @bin = File.join(@home, "bin")
    FileUtils.mkdir_p([File.join(@home, "config"), File.join(@home, "deploy/coi"), @user_home, @bin])
    FileUtils.cp(File.join(ROOT, "deploy/coi/profile.example.toml"), File.join(@home, "deploy/coi"))
    File.write(File.join(@home, "deploy/coi/pin"), <<~PIN)
      COI_VERSION=v0.18.0
      COI_INSTALLER_SHA256=#{Digest::SHA256.hexdigest(INSTALLER)}
      COI_BINARY_SHA256_amd64=#{Digest::SHA256.hexdigest(BINARY)}
      COI_BINARY_SHA256_arm64=#{Digest::SHA256.hexdigest(BINARY)}
    PIN
    config(BOX)
  end

  def teardown = FileUtils.rm_rf(@home)

  def config(line) = File.write(File.join(@home, "config/busyyaks.yml"), "launch:\n  tmux: tmux\n#{line}")

  def host(**state) = (@host = Host.new(@bin, { group: true, project: true, image: true, health: true }.merge(state)))

  def yaks(*argv, tty: true)
    out = StringIO.new
    err = StringIO.new
    stdin = StringIO.new
    stdin.define_singleton_method(:tty?) { tty }
    code = CLI::Sandbox.stub(:arch, "amd64") do
      CLI::Sandbox.stub(:install_dir, @bin) do
        CLI.run(["sandbox", *argv], home: @home, env: { "PATH" => "/usr/bin", "HOME" => @user_home, "USER" => "you" },
                                    out: out, err: err, os: "Linux", runner: @host, stdin: stdin)
      end
    end
    [code, out.string, err.string]
  end

  def fixes = @host.calls.select { _1.first == :system }.map(&:last)
  def profile = File.join(@user_home, ".coi/profiles/busyyaks/config.toml")

  def test_a_host_config_has_nothing_to_set_up_and_says_what_a_session_reaches
    config("  sandbox: null\n")
    host
    code, out, = yaks("setup")
    assert_equal 0, code
    assert_match(/run on this host as you: your SSH keys/, out)
    assert_empty @host.calls
  end

  def test_setup_on_a_bare_host_installs_the_pinned_coi_then_each_missing_piece_in_order
    host(coi: false, project: false, image: false, health: false)
    code, out, err = yaks("setup")
    assert_equal 0, code, err
    assert_equal [["env", "VERSION=v0.18.0", "INSTALL_DIR=#{@bin}", "bash"], %w[incus project create agents],
                  %w[coi build], %w[coi health --fix --profile],], fixes.map { _1.first(4) }
    assert_equal File.read(File.join(ROOT, "deploy/coi/profile.example.toml")), File.read(profile)
    assert_match(/sandbox ready/, out)
    url = "https://raw.githubusercontent.com/coipond/coi/v0.18.0/install.sh"
    # both downloads https only, TLS 1.2+
    [url, RELEASE].each do |u|
      curl = @host.calls.find { |_, argv| argv.include?(u) }&.last
      assert_equal ["curl", "--proto", "=https", "--tlsv1.2", "-fsSL", u], curl
    end
    # the release binary checked before the installer (which installs it unchecked) runs
    assert_operator @host.calls.index { _2.include?(RELEASE) }, :<, @host.calls.index { |kind, _| kind == :system }
  end

  def test_the_checks_run_with_only_the_env_they_are_given
    host(coi: true)
    yaks("check")
    checks = @host.cleans.select { %w[coi incus].include?(_1.first) }
    refute_empty checks
    assert(checks.all? { _2 == true }, checks.inspect)
  end

  def test_a_ready_host_changes_nothing
    host(coi: true)
    FileUtils.mkdir_p(File.dirname(profile))
    FileUtils.cp(File.join(ROOT, "deploy/coi/profile.example.toml"), profile)
    code, out, = yaks("setup")
    assert_equal 0, code
    assert_empty fixes
    assert_equal 7, out.lines.count { _1.start_with?("✓") }
  end

  def test_the_coi_installer_needs_a_terminal
    host(coi: false)
    code, _out, err = yaks("setup", tty: false)
    assert_equal 1, code
    assert_match(/run yaks sandbox setup in a terminal/, err)
    assert_empty fixes
  end

  def test_an_installer_that_is_not_the_pinned_one_never_runs
    host(coi: false)
    File.write(File.join(@home, "deploy/coi/pin"),
               File.read(File.join(@home, "deploy/coi/pin")).sub(/INSTALLER_SHA256=\h+/, "INSTALLER_SHA256=#{'0' * 64}"))
    code, _out, err = yaks("setup")
    assert_equal 1, code
    assert_match(/is not the installer deploy\/coi\/pin pins .*: not run/, err)
    assert_empty fixes
  end

  def test_a_binary_that_is_not_the_release_one_is_refused
    host(coi: false, tampered: true)
    code, _out, err = yaks("setup")
    assert_equal 1, code
    assert_match(/is not the v0.18.0 release binary .*sudo rm/, err)
  end

  def test_a_release_asset_that_is_not_the_pinned_one_never_reaches_the_installer
    host(coi: false, release_tampered: true)
    code, _out, err = yaks("setup")
    assert_equal 1, code
    assert_match(/coi-linux-amd64 is not the binary deploy\/coi\/pin pins .*: coi's installer not run/, err)
    assert_empty fixes
  end

  # a binary left by an earlier, refused install is never run: every setup and check hashes it first
  def test_an_installed_coi_that_is_not_the_pinned_release_is_never_run
    host(coi: true)
    File.write(@host.coi, "another build\n")
    %w[setup check].each do |sub|
      @host.calls.clear
      code, _out, err = yaks(sub)
      assert_equal 1, code
      assert_match(/is not the coi v0.18.0 release deploy\/coi\/pin pins .*not run — remove it/, err)
      assert_empty @host.calls
    end
  end

  def test_an_earlier_coi_on_path_than_the_installed_one_is_refused
    other = File.join(@home, "other-coi")
    File.write(other, BINARY)
    host(coi: false, earlier_coi: other)
    code, _out, err = yaks("setup")
    assert_equal 1, code
    assert_match(/coi: coi is #{Regexp.escape(other)}, not #{Regexp.escape(@bin)}\/coi/, err)
  end

  def test_a_group_added_but_not_in_this_login_asks_for_a_new_login
    host(coi: true, group: false, group_db: true)
    code, _out, err = yaks("setup")
    assert_equal 1, code
    assert_match(/you is in incus-admin, this login is not yet: log out and in/, err)
    host(coi: true, group: false, group_db: false)
    _code, _out, err = yaks("setup")
    assert_match(/sudo usermod -aG incus-admin you/, err)
  end

  def test_a_fix_that_does_not_take_stops_with_the_checks_reason
    host(coi: true, image: false, build_fails: true)
    code, _out, err = yaks("setup") # setup is bounded: a repeated fix fails the fixes assertion, never hangs
    assert_equal 1, code
    assert_equal [%w[coi build]], fixes
    assert_equal "yaks: image: coi-default (profile busyyaks) is not in Incus project agents: nope — fix: coi build\n",
                 err
  end

  def test_check_on_a_host_config_says_what_a_session_reaches
    config("  sandbox: null\n")
    host
    code, out, = yaks("check")
    assert_equal 0, code
    assert_match(/run on this host as you/, out)
    assert_empty @host.calls
  end

  def test_a_different_profile_is_never_overwritten
    host(coi: true)
    FileUtils.mkdir_p(File.dirname(profile))
    File.write(profile, "# mine\n")
    Busyyaks::SandboxSetup.stub(:profile_check, ->(*) { Busyyaks::SandboxSetup.check("profile", false, "invalid") }) do
      code, _out, err = yaks("setup")
      assert_equal 1, code
      assert_match(/profile: invalid/, err)
    end
    assert_equal "# mine\n", File.read(profile)
  end

  def test_check_only_reports
    host(coi: true, health: false)
    code, out, err = yaks("check")
    assert_equal 1, code
    assert_match(/✗ profile/, out)
    assert_match(/sandbox checks fail/, err)
    assert_empty fixes
  end

  def test_usage
    host
    assert_equal 2, yaks("nope").first
    assert_equal 2, yaks("setup", "--force").first
  end
end
