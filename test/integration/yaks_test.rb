# frozen_string_literal: true

# Standalone (no test_helper, no app): also runs on the oldest host Ruby yaks supports (scripts/ci/test.sh host).
require "minitest/autorun"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# bin/yaks run for real: a throwaway checkout holding ONLY bin/yaks and the files it requires (so the CLI
# loads on a host without the app's gems), reached through a symlink on PATH from another directory, against stub
# docker / xdg-open that log their argv. The checkout it runs is the symlink's target, whatever the cwd.
class YaksTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  FILES = ["bin/yaks", "cli/yaks.rb", *Dir.glob("cli/yaks/*.rb", base: ROOT),
           "vendor/agents_kanban/ruby/lib/agents_kanban/ci_required.rb",
           "vendor/agents_kanban/ruby/lib/agents_kanban/errors.rb", "lib/busyyaks/clock.rb", "lib/busyyaks/env_file.rb",
           "lib/busyyaks/dashboard_url.rb", "lib/busyyaks/deploy_template.rb", "lib/busyyaks/agent_collector.rb",
           "lib/busyyaks/updates.rb", "lib/busyyaks/home.rb", "lib/busyyaks/sandbox_setup.rb",
           "lib/busyyaks/sandbox.rb", "lib/busyyaks/launcher_rules.rb",].freeze

  def setup
    @root = File.realpath(Dir.mktmpdir("yaks"))
    # a checkout path with a space and shell specials: argv arrays carry it as one word
    @home = File.join(@root, "my check$out")
    @bin = File.join(@root, "bin")
    @cwd = File.join(@root, "elsewhere")
    @log = File.join(@root, "calls.log")
    FILES.each do |f|
      FileUtils.mkdir_p(File.join(@home, File.dirname(f)))
      FileUtils.cp(File.join(ROOT, f), File.join(@home, f), preserve: true)
    end
    FileUtils.mkdir_p([@bin, @cwd])
    File.write(File.join(@home, ".env"), "PUBLIC_HOST=\nWEB_HOST_PORT=8080\n")
    File.symlink(File.join(@home, "bin/yaks"), File.join(@bin, "yaks"))
    File.symlink(RbConfig.ruby, File.join(@bin, "ruby"))
    %w[docker xdg-open].each { |c| stub(c) }
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def stub(name)
    path = File.join(@bin, name)
    File.write(path, "#!/bin/sh\nprintf '%s' '#{name}' >> '#{@log}'\nfor a; do printf ' [%s]' \"$a\" >> '#{@log}'; done\n" \
                     "echo >> '#{@log}'\n")
    File.chmod(0o755, path)
  end

  def yaks(*argv, chdir: @cwd)
    Open3.capture3({ "PATH" => "#{@bin}:/usr/bin:/bin", "DISPLAY" => ":0" }, "yaks", *argv, chdir: chdir,
                   unsetenv_others: true)
  end

  def calls = File.exist?(@log) ? File.read(@log) : ""

  def test_logs_run_compose_on_the_symlinked_checkout
    _out, err, status = yaks("server", "logs", "-f", "web")
    assert_equal 0, status.exitstatus, err
    assert_equal "docker [compose] [--project-directory] [#{@home}] [-f] [#{@home}/docker-compose.yml] [logs] " \
                 "[--follow] [web]\n", calls
  end

  def test_panel_opens_the_dashboard
    _out, err, status = yaks("panel")
    assert_equal 0, status.exitstatus, err
    assert_equal "xdg-open [http://127.0.0.1:8080]\n", calls
    out, _err, status = yaks("panel", "--print")
    assert_equal [0, "http://127.0.0.1:8080\n"], [status.exitstatus, out]
  end

  # `yaks ci required` reads the workflow file of the project of the current directory — from a linked worktree,
  # through its `.git` file and `commondir`, to the main checkout's git-ignored file (no git child: the stub PATH has none)
  def test_ci_required_from_a_linked_worktree_reads_the_main_checkouts_workflow_file
    main = File.join(@root, "main")
    FileUtils.mkdir_p([File.join(main, ".git/worktrees/wt"), File.join(main, ".busyyaks")])
    File.write(File.join(main, ".busyyaks/workflow.yml"),
               "columns: []\ntransitions: []\nci_required:\n  acme/widget: [ci, \"CI / Tests (linux, arm64)\"]\n")
    File.write(File.join(main, ".git/worktrees/wt/commondir"), "../..\n")
    wt = File.join(@root, "wt")
    FileUtils.mkdir_p(File.join(wt, "lib"))
    File.write(File.join(wt, ".git"), "gitdir: #{main}/.git/worktrees/wt\n")
    out, err, status = yaks("ci", "required", "acme/widget", chdir: File.join(wt, "lib"))
    assert_equal [0, "ci\nCI / Tests (linux, arm64)\n"], [status.exitstatus, out], err
    out, err, status = yaks("ci", "required", "acme/other", chdir: wt)
    assert_equal [1, ""], [status.exitstatus, out]
    assert_includes err, "#{main}/.busyyaks/workflow.yml: ci_required does not list acme/other"
  end

  def test_a_usage_error_exits_2
    _out, err, status = yaks("nope")
    assert_equal 2, status.exitstatus
    assert_includes err, 'yaks: unknown command "nope"'
    assert_empty calls
  end
end
