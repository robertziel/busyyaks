# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"
require "etc"
require "shellwords"
require "rbconfig"

# deploy/install-launcher.sh run for real against stub tools (systemctl, git, tmux, claude; ruby is the real one: the
# script reads .env through bin/env) in a throwaway
# checkout: a successful install exits 0 however long `systemctl status` is (`status | head -5` under
# pipefail exited 141 from SIGPIPE), and a unit that is not active after the restart fails loudly with its status.
# The launcher's own start checks are `bin/launcher --check` (its rules: test/integration/launcher_start_test.rb, the
# run dir's: launcher_rules_test.rb): here a stub launcher records the call and refuses when told to. Two ways to run
# it (deploy/host-program.sh, card 777): the checkout's Ruby, or install.sh's packaged binary (BUSYYAKS_BIN).
class InstallLauncherTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = File.join(ROOT, "deploy/install-launcher.sh")
  UNIT = File.join(ROOT, "deploy/busyyaks-launcher.service")
  # what the script runs from its own checkout: the one .env reader and the file it requires
  ENV_READER = %w[bin/env lib/busyyaks/env_file.rb lib/busyyaks/home.rb deploy/host-program.sh].freeze

  def setup
    # under this user's home, never /tmp: the run dir's parents must not be writable by another user
    @root = File.realpath(Dir.mktmpdir("install-launcher", Etc.getpwuid(Process.uid).dir))
    # a checkout path holding sed's specials: the rendered unit must still name it exactly
    @dir = File.join(@root, "check#out&co")
    @run = File.join(@root, "state/run")
    @projects = File.join(@root, "projects")
    FileUtils.mkdir_p(@projects)
    @bin = File.join(@root, "bin")
    @home = File.join(@root, "home")
    @log = File.join(@root, "systemctl.log")
    FileUtils.mkdir_p([File.join(@dir, "deploy"), File.join(@dir, "config"), @bin, @home])
    ENV_READER.each do |f|
      FileUtils.mkdir_p(File.join(@dir, File.dirname(f)))
      FileUtils.cp(File.join(ROOT, f), File.join(@dir, f), preserve: true)
    end
    FileUtils.cp(SCRIPT, File.join(@dir, "deploy"))
    FileUtils.cp(UNIT, File.join(@dir, "deploy"))
    write_env(@run)
    %w[busyyaks.yml kanban.yml].each { |f| File.write(File.join(@dir, "config", f), "{}\n") }
    %w[git tmux claude].each { |c| stub(c, "exit 0") }
    @calls = File.join(@root, "launcher-calls")
    # bin/launcher --check: records its argv and the Ruby / install variables it sees; @refuse holds a refusal
    @refuse = File.join(@root, "refuse")
    File.write(File.join(@dir, "bin/launcher"), <<~RUBY)
      seen = %w[RUBYOPT BUSYYAKS_HOME TEBAKO_HOME].map { |k| "\#{k}=\#{ENV.fetch(k, '-')}" }
      File.write(#{@calls.inspect}, "\#{ARGV.join(' ')} \#{seen.join(' ')}\n", mode: "a")
      abort File.read(#{@refuse.inspect}) if File.exist?(#{@refuse.inspect})
      puts "launcher: ok"
    RUBY
    File.symlink(RbConfig.ruby, File.join(@bin, "ruby"))
    stub("sleep", "exit 0")
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_an_active_unit_exits_zero_with_a_long_status
    systemctl(active: true)
    out, err, status = install
    assert_equal 0, status.exitstatus, err
    assert_equal "launcher: ok\nbusyyaks-launcher.service: active\n", out
    refute_includes File.read(@log), "status", "an active unit's status is not printed"
    assert_includes File.read(@log), "restart busyyaks-launcher.service"
    assert File.exist?(File.join(@home, ".config/systemd/user/busyyaks-launcher.service"))
  end

  def test_an_inactive_unit_fails_with_its_status
    systemctl(active: false)
    out, err, status = install
    assert_equal 1, status.exitstatus
    assert_equal "launcher: ok\n", out
    assert_includes err, "status line 1999"
    assert_includes err, "(systemctl status exited 3)"
    assert_includes err, "busyyaks-launcher.service is not active after the restart"
  end

  def test_the_unit_runs_the_checkouts_ruby_after_the_launchers_check
    systemctl(active: true)
    # a caller under `bundle exec` (RUBYOPT + BUNDLER_SETUP, which RubyGems requires at boot): the check gets neither
    _out, err, status = install("RUBYOPT" => "-rbundler/setup", "BUNDLER_SETUP" => "bundler/setup")
    assert_equal 0, status.exitstatus, err
    unit = File.read(File.join(@home, ".config/systemd/user/busyyaks-launcher.service"))
    assert_includes unit, "WorkingDirectory=#{@dir}\n"
    assert_includes unit, "ExecStart=#{File.join(@bin, 'ruby')} #{@dir}/bin/launcher\n"
    refute_includes unit, "__ENV__"
    refute_includes unit, "BUSYYAKS_HOME"
    assert_equal "--check RUBYOPT=- BUSYYAKS_HOME=- TEBAKO_HOME=-\n", File.read(@calls)
  end

  # install.sh's packaged binary: no Ruby on PATH; the unit runs `<binary> launcher` with the install and the runtime
  # cache named, and a caller's Ruby variables never reach the binary
  def test_with_the_packaged_binary_no_ruby_is_needed
    systemctl(active: true)
    FileUtils.rm_f(File.join(@bin, "ruby"))
    # `busyyaks env` = the real bin/env (the .env reader; absolute Ruby: none on PATH), anything else recorded
    stub("busyyaks", <<~SH)
      echo "$* RUBYOPT=${RUBYOPT:--} BUSYYAKS_HOME=$BUSYYAKS_HOME TEBAKO_HOME=$TEBAKO_HOME" >> #{@calls}
      [ "$1" = env ] && { shift; exec #{RbConfig.ruby} #{File.join(@dir, 'bin/env').shellescape} "$@"; }
      exit 0
    SH
    cache = File.join(@root, "tebako")
    _out, err, status = install("BUSYYAKS_BIN" => File.join(@bin, "busyyaks"), "TEBAKO_HOME" => cache,
                                "RUBYOPT" => "-rbundler/setup")
    assert_equal 0, status.exitstatus, err
    seen = "RUBYOPT=- BUSYYAKS_HOME=#{@dir} TEBAKO_HOME=#{cache}"
    assert_equal ["env HOST_UID HOST_GID LAUNCHER_RUN_DIR PROJECTS_ROOT LAUNCHER_STATE_DIR CLAUDE_SESSIONS_DIR #{seen}",
                  "launcher --check #{seen}",], File.readlines(@calls, chomp: true)
    unit = File.read(File.join(@home, ".config/systemd/user/busyyaks-launcher.service"))
    assert_includes unit, "ExecStart=#{File.join(@bin, 'busyyaks')} launcher\n"
    assert_includes unit, "Environment=BUSYYAKS_HOME=#{@dir}\nEnvironment=TEBAKO_HOME=#{cache}\n"
    _out, err, status = install("BUSYYAKS_BIN" => File.join(@bin, "busyyaks"))
    assert_equal 1, status.exitstatus
    assert_includes err, "TEBAKO_HOME must be an absolute path with BUSYYAKS_BIN"
    _out, err, status = install("BUSYYAKS_BIN" => "busyyaks", "TEBAKO_HOME" => cache)
    assert_equal 1, status.exitstatus
    assert_includes err, "BUSYYAKS_BIN must be an absolute path"
  end

  # the launcher's check refuses (a bad run dir, a bad config): its reason, and nothing installed
  def test_a_refused_launcher_check_installs_nothing
    systemctl(active: true)
    File.write(@refuse, ".env LAUNCHER_RUN_DIR /x overlaps PROJECTS_ROOT")
    _out, err, status = install
    assert_equal 1, status.exitstatus
    assert_includes err, "overlaps PROJECTS_ROOT"
    refute File.exist?(File.join(@home, ".config/systemd/user/busyyaks-launcher.service"))
  end

  # the .env group 3 values the README says to fill before installing: each empty one named, nothing installed
  def test_the_launchers_own_env_values_must_be_filled_first
    env = File.join(@dir, ".env")
    File.write(env, File.read(env).sub(/^LAUNCHER_STATE_DIR=.*$/, "LAUNCHER_STATE_DIR="))
    systemctl(active: true)
    _out, err, status = install
    assert_equal 1, status.exitstatus
    assert_includes err, ".env: missing or empty LAUNCHER_STATE_DIR"
    assert_includes err, "fill those in .env (group 3, the host launcher)"
    refute File.exist?(File.join(@home, ".config/systemd/user/busyyaks-launcher.service"))
  end

  def test_a_missing_file_points_at_bin_setup
    File.delete(File.join(@dir, "config/kanban.yml"))
    systemctl(active: true)
    _out, err, status = install
    assert_equal 1, status.exitstatus
    assert_includes err, "config/kanban.yml missing: run bin/setup, then bin/setup check"
  end

  private

  def write_env(run_dir)
    File.write(File.join(@dir, ".env"), "HOST_UID=#{Process.uid}\nHOST_GID=#{Process.gid}\nLAUNCHER_RUN_DIR=#{run_dir}\n" \
                                        "PROJECTS_ROOT=#{@projects}\nLAUNCHER_STATE_DIR=#{@root}/state/launcher\n" \
                                        "CLAUDE_SESSIONS_DIR=#{@root}/sessions\n")
  end

  def stub(name, body)
    path = File.join(@bin, name)
    File.write(path, "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, path)
  end

  # `status` prints far more than a pipe buffer, as a real unit with a long journal does, and exits 3 (inactive)
  def systemctl(active:)
    stub("systemctl", <<~SH)
      echo "$*" >> #{@log}
      case "$*" in
        *is-active*) exit #{active ? 0 : 3} ;;
        *" status "*) i=0; while [ $i -lt 2000 ]; do echo "status line $i"; i=$((i+1)); done; exit 3 ;;
      esac
      exit 0
    SH
  end

  def install(more = {})
    env = { "PATH" => "#{@bin}:/usr/bin:/bin", "HOME" => @home, "BUSYYAKS_BIN" => nil, "TEBAKO_HOME" => nil,
            "RUBYOPT" => nil, }.merge(more)
    Open3.capture3(env, "bash", File.join(@dir, "deploy/install-launcher.sh"))
  end
end
