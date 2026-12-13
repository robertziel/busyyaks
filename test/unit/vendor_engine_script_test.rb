# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"
require "fileutils"

# scripts/vendor-kanban-engine.sh runs the engine's react suite in the shape of the engine's own CI stage: the CPUs its
# checkout's scripts/ci/runner.env names, as the container's quota and as vitest's worker count. The script is copied
# into a throwaway tree and syncs from a throwaway engine repo, with a stub `docker` that records its argv.
class VendorEngineScriptTest < Minitest::Test
  SCRIPT = File.expand_path("../../scripts/vendor-kanban-engine.sh", __dir__)
  NOTES = %w[vendor/agents_kanban/VENDOR.md frontend/src/vendor/VENDOR.md].freeze
  SYNCED = "vendor/agents_kanban/ruby/engine.rb"
  # docker: records its argv; `info` answers STUB_NCPU; the react run EXECUTES its `sh -euc` script here (with the `-e`
  # variables), so the in-container cpu.max read-back really runs, against the stub cat and npx below
  STUB_DOCKER = <<~'SH'
    #!/bin/sh
    printf '%s\n' "$*" | tr '\n' ' ' >> "$DOCKER_LOG"; echo >> "$DOCKER_LOG"
    [ "$1" = info ] && { echo "$STUB_NCPU"; exit 0; }
    case "$*" in
      *cpu.max*)
        prev=''
        for a; do
          [ "$prev" = -e ] && export "$a"
          prev=$a; last=$a
        done
        exec sh -euc "$last" ;;
    esac
  SH
  # cat: the container's cpu.max is STUB_CPU_MAX (unset = the file is missing); any other file is the real cat's
  STUB_CAT = <<~'SH'
    #!/bin/sh
    if [ "$1" = /sys/fs/cgroup/cpu.max ]; then
      [ -n "${STUB_CPU_MAX+x}" ] || { echo "cat: $1: No such file or directory" >&2; exit 1; }
      echo "$STUB_CPU_MAX"; exit 0
    fi
    exec /bin/cat "$@"
  SH
  STUB_NPX = <<~'SH'
    #!/bin/sh
    printf 'npx %s\n' "$*" >> "$DOCKER_LOG"
    case "$*" in *vitest*) exit "$VITEST_EXIT" ;; esac
  SH

  def setup
    @dir = File.realpath(Dir.mktmpdir("vendor-engine"))
    @log = File.join(@dir, "docker.log")
    write("bin/docker", STUB_DOCKER, mode: 0o755)
    write("bin/cat", STUB_CAT, mode: 0o755)
    write("bin/npx", STUB_NPX, mode: 0o755)
    write("repo/scripts/vendor-kanban-engine.sh", File.read(SCRIPT), mode: 0o755)
    NOTES.each { write("repo/#{_1}", "License: Apache-2.0\n") }
    { "ruby/engine.rb" => "1\n", "fixtures/a.json" => "{}\n", "react/src/index.ts" => "export {};\n",
      "SPEC.md" => "spec\n", "config.example.yml" => "a: 1\n",
      "LICENSE" => "Apache License\nVersion 2.0\n", }.each { |path, body| write("engine/#{path}", body) }
    git("init", "-q")
    git("add", ".")
    git("-c", "user.name=t", "-c", "user.email=t", "commit", "-q", "--no-gpg-sign", "-m", "engine")
  end

  def teardown = FileUtils.rm_rf(@dir)

  def write(path, body, mode: 0o644)
    full = File.join(@dir, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, body)
    File.chmod(mode, full)
  end

  def git(*)
    out, status = Open3.capture2e("git", "-C", File.join(@dir, "engine"), *)
    assert status.success?, out
  end

  def runner_env(body) = write("engine/scripts/ci/runner.env", body)

  # cpu_max: what the container's /sys/fs/cgroup/cpu.max holds (nil = no such file) · ncpu: what `docker info` says
  def vendor(vitest_exit: 0, cpu_max: "300000 100000", ncpu: "8")
    env = { "PATH" => "#{@dir}/bin:#{ENV.fetch('PATH')}", "DOCKER_LOG" => @log, "VITEST_EXIT" => vitest_exit.to_s,
            "KANBAN_ENGINE" => File.join(@dir, "engine"), "STUB_NCPU" => ncpu, "STUB_CPU_MAX" => cpu_max, }
    Open3.capture3(env, File.join(@dir, "repo/scripts/vendor-kanban-engine.sh"))
  end

  def docker_calls = File.exist?(@log) ? File.readlines(@log, chomp: true) : []
  def containers = docker_calls.grep(/\A(build|run) /)
  def vitest_ran? = docker_calls.any? { _1.start_with?("npx vitest") }
  def synced? = File.exist?(File.join(@dir, "repo", SYNCED))

  def test_the_react_suite_gets_the_cpus_and_the_workers_the_engines_runner_env_names
    runner_env("# the runner\n\nCI_RUNNER_CPUS=3\n")
    _out, err, status = vendor
    assert status.success?, err
    run = docker_calls.find { _1.start_with?("run ") && _1.include?("vitest") }
    assert_includes run, "run --rm --cpus 3 -e CI_RUNNER_CPUS=3 "
    assert_includes run, 'npx vitest run --maxWorkers="$CI_RUNNER_CPUS"'
    assert_operator run.index("/sys/fs/cgroup/cpu.max"), :<, run.index("vitest"), "the quota is read back first"
    assert synced?
  end

  def test_a_runner_env_without_the_count_stops_the_sync_before_any_container
    { nil => "runner.env is missing", "# no key\n" => "must be a positive integer (is '')",
      "CI_RUNNER_CPUS=0\n" => "must be a positive integer (is '0')",
      "CI_RUNNER_CPUS=four\n" => "must be a positive integer (is 'four')",
      "CI_RUNNER_CPUS=4\nMORE=1\n" => "unknown line: MORE=1", }.each do |body, refusal|
      runner_env(body) if body
      _out, err, status = vendor
      assert_equal 1, status.exitstatus, body.inspect
      assert_includes err, refusal
      assert_empty docker_calls, body.inspect
      refute synced?
    end
  end

  # the quota is read back INSIDE the container (cat /sys/fs/cgroup/cpu.max, run for real here against a stub): the right
  # value runs vitest; a wrong one or none stops the sync with the reason, before tsc and vitest
  def test_the_quota_read_back_passes_a_right_value_and_stops_on_a_wrong_or_missing_one
    runner_env("CI_RUNNER_CPUS=3\n")
    _out, err, status = vendor(cpu_max: "300000 100000")
    assert status.success?, err
    assert vitest_ran?
    FileUtils.rm_rf(File.join(@dir, "repo/vendor/agents_kanban/ruby"))
    { "max 100000" => "(cpu.max: max 100000)", "400000 100000" => "(cpu.max: 400000 100000)",
      nil => "cannot read /sys/fs/cgroup/cpu.max", }.each do |cpu_max, refusal|
      File.delete(@log)
      _out, err, status = vendor(cpu_max: cpu_max)
      assert_equal 1, status.exitstatus, cpu_max.inspect
      assert_includes err, refusal
      refute vitest_ran?, "#{cpu_max.inspect}: no tsc, no vitest"
      refute docker_calls.any? { _1.start_with?("npx") }
      refute synced?
    end
  end

  # fewer CPUs than the shape names: refused by name before any container is built or run
  def test_a_host_with_fewer_cpus_than_the_runners_shape_is_refused_before_any_container
    runner_env("CI_RUNNER_CPUS=4\n")
    { "2" => "the Docker host has 2 CPUs, the react suite's shape needs 4 (",
      "" => "did not say how many CPUs the host has (got '')", "many" => "(got 'many')", }.each do |ncpu, refusal|
      File.delete(@log) if File.exist?(@log)
      _out, err, status = vendor(ncpu: ncpu)
      assert_equal 1, status.exitstatus, ncpu
      assert_includes err, refusal
      assert_equal ["info --format {{.NCPU}} "], docker_calls, "only the CPU question was asked"
      refute synced?
    end
    File.delete(@log)
    _out, err, status = vendor(ncpu: "4", cpu_max: "400000 100000")
    assert status.success?, "exactly the CPUs it names is enough: #{err}"
  end

  def test_a_red_react_suite_copies_nothing
    runner_env("CI_RUNNER_CPUS=4\n")
    _out, _err, status = vendor(vitest_exit: 1)
    assert_equal 1, status.exitstatus
    refute synced?
  end
end
