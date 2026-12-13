# frozen_string_literal: true

require "test_helper"
require "json"
require "open3"
require "yaml"
require "socket"
require "tmpdir"

# The CI's one stage list (scripts/ci/stages) and the three places that read it: scripts/ci/test.sh, the Jenkinsfile and
# .github/workflows/ci.yml (run by GitHub Actions and by Gitea Actions). A stage named anywhere else fails here.
class CiPipelineTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  STAGES = File.join(ROOT, "scripts/ci/stages")
  TEST_SH = File.read(File.join(ROOT, "scripts/ci/test.sh"))
  JENKINSFILE = File.read(File.join(ROOT, "Jenkinsfile"))
  WORKFLOW_PATH = File.join(ROOT, ".github/workflows/ci.yml")
  WORKFLOW = YAML.load_file(WORKFLOW_PATH)

  def stages(*args)
    out, err, status = Open3.capture3(STAGES, *args)
    assert_predicate status, :success?, err
    out
  end

  def gates = JSON.parse(stages("gates"))
  def install = JSON.parse(stages("install"))
  def code(text, comment) = text.lines.grep_v(/^\s*#{Regexp.escape(comment)}/).join

  def test_the_lists_are_data_json_for_the_matrices_and_words_for_bash
    assert_equal %w[lint ruby ruby-pg frontend flake audit secrets host distros binary], gates
    assert_equal %w[install install-pg], install
    assert_equal "machine-image\n", stages("prepare")
    assert_equal gates.join(" ") + "\n", stages("words", "gates")
    assert_equal install.join(" ") + "\n", stages("words", "install")
    assert_equal %w[update update-pg], JSON.parse(stages("manual"))
  end

  def test_an_unknown_list_is_refused
    _o, _e, status = Open3.capture3(STAGES, "words", "nope")

    assert_equal 2, status.exitstatus
    _o, _e, status = Open3.capture3(STAGES)

    assert_equal 2, status.exitstatus
  end

  def test_every_listed_stage_has_its_suite_in_test_sh
    (gates + install + JSON.parse(stages("manual")) + [stages("prepare").strip]).each do |name|
      assert_match(/^#{Regexp.escape(name)}_suite\(\)/, TEST_SH, "test.sh has no #{name}_suite")
    end
  end

  def test_test_sh_reads_the_list_and_writes_no_stage_list_of_its_own
    body = code(TEST_SH, "#")

    assert_includes body, "scripts/ci/stages words gates"
    refute_match(/\blint ruby ruby-pg\b/, body)
    refute_match(/\binstall install-pg\b/, body)
  end

  # ── the Jenkinsfile ──

  def test_the_jenkinsfile_builds_its_parallel_stages_from_the_list
    body = code(JENKINSFILE, "//")

    assert_includes body, "scripts/ci/stages"
    assert_includes body, "parallel(stageBranches('gates'))"
    assert_includes body, "parallel(stageBranches('install'))"
  end

  def test_the_jenkinsfile_names_no_stage_but_the_one_that_needs_a_credential
    body = code(JENKINSFILE, "//").gsub(%r{//.*$}, "").gsub(/stage(Branches|Words)\('\w+'\)/, "")
    named = (gates + install + [stages("prepare").strip]).select { |n| body.match?(/['"]#{Regexp.escape(n)}['"]/) }

    assert_equal ["audit"], named
  end

  # one credential per forge, picked once in Checkout by `scripts/ci/forge kind`: the GitHub PAT is never FORGE_TOKEN on Gitea
  def test_the_jenkinsfile_binds_the_forge_token_by_the_origins_forge_and_the_audit_the_github_one
    body = code(JENKINSFILE, "//")
    binds = body.scan(/credentialsId:\s*([^,)]+),\s*variable:\s*'(\w+)'/)

    assert_includes body, "scripts/ci/forge kind"
    assert_match(/case 'github': return 'github-pat'/, body)
    assert_match(/case 'gitea': return 'gitea-token'/, body)
    assert_includes binds, ["env.FORGE_CREDENTIAL", "FORGE_TOKEN"]
    assert_includes binds, ["'github-read'", "CI_GITHUB_READ_TOKEN"]
    refute_includes binds, ["'github-pat'", "CI_GITHUB_READ_TOKEN"], "the audit runs the change's code: no write token"
    refute_includes binds, ["'github-pat'", "FORGE_TOKEN"], "the GitHub token must never be the forge token on a Gitea origin"
    refute_includes binds, ["'gitea-token'", "CI_GITHUB_READ_TOKEN"]
    assert_equal ["'github-read'"], binds.select { _2 == "CI_GITHUB_READ_TOKEN" }.map(&:first)
    assert_equal 1, body.scan(/credentialsId:[^)]*variable:\s*'FORGE_TOKEN'/).size, "one place binds FORGE_TOKEN"
    assert_equal %w[env.FORGE_CREDENTIAL], binds.select { _2 == "FORGE_TOKEN" }.map(&:first)
    assert_match(/default: error\(/, body, "an unknown forge fails the build, no substitute")
  end

  def test_the_jenkinsfile_calls_the_forge_adapter_not_the_github_script
    body = code(JENKINSFILE, "//")

    assert_includes body, "scripts/ci/forge"
    refute_includes body, "scripts/ci/github"
    refute_path_exists File.join(ROOT, "scripts/ci/github")
    refute_match(/\bGH_TOKEN\b|\bGH_REPO\b/, body)
  end

  # ── the workflow ──

  def jobs = WORKFLOW.fetch("jobs")

  def test_the_workflow_is_the_only_one_and_gitea_has_none_of_its_own
    refute_path_exists File.join(ROOT, ".gitea/workflows"), "a .gitea/workflows file shadows .github/workflows on Gitea"
    assert_equal ["ci.yml"], Dir.children(File.join(ROOT, ".github/workflows"))
  end

  def test_the_matrices_come_from_the_stage_list
    lists = jobs.fetch("config").fetch("steps").map { |s| s["run"] }.compact.join
    assert_includes lists, "scripts/ci/stages gates"
    assert_includes lists, "scripts/ci/stages install"
    assert_equal "${{ fromJSON(needs.config.outputs.gates) }}", jobs.dig("gates", "strategy", "matrix", "stage")
    assert_equal "${{ fromJSON(needs.config.outputs.install) }}", jobs.dig("install", "strategy", "matrix", "stage")
    [jobs["gates"], jobs["install"]].each { |j| assert_equal false, j.dig("strategy", "fail-fast") }
  end

  def test_the_workflow_runs_stages_only_through_the_list_and_runs_no_all
    runs = jobs.values.flat_map { |j| j["steps"].map { |st| st["run"] }.compact }.join("\n")

    refute_match(/test\.sh all\b/, runs)
    named = runs.scan(%r{scripts/ci/test\.sh\s+(?!"\$)(\S+)}).flatten
    assert_equal ["audit"], named.uniq, "only the daily audit job names a stage"
  end

  # a push to any branch triggers; only the default branch's push runs a job, and no branch is named in the file
  def test_the_workflow_names_no_branch_and_a_push_runs_only_on_the_default_branch
    triggers = WORKFLOW.fetch(true)
    refute_includes triggers.fetch("push").to_h.keys, "branches", "a push filter would name a branch"
    body = code(File.read(WORKFLOW_PATH), "#")
    refute_match(/\b(main|master|local)\b/, body.gsub("default_branch", ""), "a branch name in the workflow")
    %w[config ci].each do |job|
      assert_includes jobs.dig(job, "if"), "github.ref_name == github.event.repository.default_branch", job
      assert_includes jobs.dig(job, "if"), "github.event_name != 'push'", job
    end
    (jobs.keys - %w[config ci alert]).each do |j|
      assert_includes jobs[j]["needs"].to_s, "config", "#{j} runs only after config"
    end
  end

  # GitHub takes a skipped job for a passed required check: the one a branch push skips must not be called `ci`
  def test_the_skipped_job_of_a_branch_push_does_not_carry_the_required_name
    assert_equal "${{ github.event_name == 'push' && github.ref_name != github.event.repository.default_branch " \
                 "&& 'ci-not-run-on-branch-push' || 'ci' }}", jobs.dig("ci", "name")
    (jobs.keys - ["ci"]).each { |j| refute_equal "ci", jobs[j]["name"], j }
  end

  # the install jobs need sudo on a throwaway VM, the gates only a Docker daemon: two variables, so the gates can run on
  # machines the install jobs cannot
  def test_the_runners_are_variables_with_no_default
    %w[gates audit].each { |j| assert_equal "${{ vars.CI_GATES_RUNNER }}", jobs.dig(j, "runs-on"), j }
    assert_equal "${{ vars.CI_INSTALL_RUNNER }}", jobs.dig("install", "runs-on")
    refute_match(/vars\.CI_(GATES|INSTALL)_RUNNER\s*\|\|/, File.read(WORKFLOW_PATH))
    # the one variable an older workflow used for both: a branch that still has it keeps its install jobs where they were
    refute_match(/\bCI_RUNNER\b/, File.read(WORKFLOW_PATH))
  end

  # a gate may run in a job container that talks to the host's daemon: a directory the stage hands to that daemon must be
  # on the one mount both see, the workspace (the audit stage failed there with runner.temp)
  def test_the_gates_hand_the_daemon_directories_of_the_workspace_only
    envs = %w[gates audit].flat_map { |j| jobs.dig(j, "steps").map { _1["env"].to_h } }

    assert_equal ["${{ github.workspace }}/tmp/github-etags"], envs.filter_map { _1["CI_GITHUB_CACHE_DIR"] }.uniq
    refute_includes envs.flat_map(&:values).join("\n"), "runner.temp"
  end

  def test_an_unset_runner_variable_fails_the_config_job_naming_it
    step = jobs.dig("config", "steps").find { _1["id"] == "lists" }
    set = { "CI_GATES_RUNNER" => "gate-label", "CI_INSTALL_RUNNER" => "vm-label" }

    assert_equal set.keys.sort, step["env"].keys.sort
    set.each_key do |name|
      Dir.mktmpdir do |dir|
        output = File.join(dir, "output")
        env = set.merge(name => "", "GITHUB_OUTPUT" => output)
        _, err, status = Open3.capture3(env, "bash", "-e", "-c", step["run"], chdir: ROOT)

        refute_predicate status, :success?, name
        assert_includes err, "the repository variable #{name} is not set"
        refute_path_exists output, "no stage list is handed on"
      end
    end
  end

  def test_the_config_job_hands_the_stage_lists_on_when_both_runners_are_set
    step = jobs.dig("config", "steps").find { _1["id"] == "lists" }
    Dir.mktmpdir do |dir|
      output = File.join(dir, "output")
      env = { "CI_GATES_RUNNER" => "gate-label", "CI_INSTALL_RUNNER" => "vm-label", "GITHUB_OUTPUT" => output }
      _, err, status = Open3.capture3(env, "bash", "-e", "-c", step["run"], chdir: ROOT)

      assert_predicate status, :success?, err
      assert_match(/\Agates=\[.+\]\ninstall=\[.+\]\n\z/, File.read(output))
    end
  end

  def test_the_summary_job_needs_every_job_that_gates_and_runs_always
    ci = jobs.fetch("ci")

    assert_equal (jobs.keys - %w[ci alert]).sort, ci.fetch("needs").sort
    assert_match(/\Aalways\(\)/, ci.fetch("if").delete_prefix("${{ ").strip)
  end

  # the install stages' machines run only on a ROOTLESS daemon (machine-run refuses any other): each install job starts one
  # before its stage, and the guard itself stays as it is
  def test_every_install_job_starts_a_rootless_daemon_before_its_stage
    steps = jobs.fetch("install").fetch("steps")
    rootless = steps.index { _1["run"] == "scripts/ci/rootless-docker" }
    stage = steps.index { _1["run"].to_s.include?("scripts/ci/test.sh") }

    refute_nil rootless, "the install job never calls scripts/ci/rootless-docker"
    assert_operator rootless, :<, stage
    refute_includes jobs.fetch("install")["if"].to_s, "CI_INSTALL", "the install stages have no switch"
    assert_includes File.read(File.join(ROOT, "scripts/ci/machine-run")), "the Docker daemon is not rootless"
  end

  def test_the_rootless_script_fails_loudly_and_hands_its_daemon_to_the_job
    script = File.read(File.join(ROOT, "scripts/ci/rootless-docker"))

    assert_match(/\A#!\/usr\/bin\/env bash\n/, script)
    assert_includes script, "set -euo pipefail"
    assert_includes script, "dockerd-rootless-setuptool.sh install"
    assert_includes script, "name=rootless"
    assert_includes script, ">> \"$GITHUB_ENV\""
    refute_match(/\|\|\s*true/, script)
    out, status = Open3.capture2e({ "GITHUB_ENV" => nil }, File.join(ROOT, "scripts/ci/rootless-docker"))

    refute_predicate status, :success?
    assert_match(/GITHUB_ENV is not set/, out)
  end

  # ── scripts/ci/summary: the verdict of the one required job, every combination ──

  SUMMARY = File.join(ROOT, "scripts/ci/summary")
  OK = "success"

  def verdict(event, config: OK, gates: OK, install: OK, audit: "skipped")
    env = { "CI_EVENT" => event, "CI_RESULT_CONFIG" => config, "CI_RESULT_GATES" => gates,
            "CI_RESULT_INSTALL" => install, "CI_RESULT_AUDIT" => audit, }
    out, err, status = Open3.capture3(env, SUMMARY)
    [status.exitstatus, out + err]
  end

  def test_the_summary_passes_exactly_when_every_job_that_had_to_run_succeeded
    passes = {
      "push, all green, audit skipped" => verdict("push"),
      "pull_request, all green" => verdict("pull_request"),
      "workflow_dispatch, all green" => verdict("workflow_dispatch"),
      "schedule: audit green, gates and install skipped" =>
        verdict("schedule", gates: "skipped", install: "skipped", audit: OK),
    }
    passes.each { |name, (code, out)| assert_equal 0, code, "#{name} must pass: #{out}" }
    fails = {
      "a failed gate" => verdict("push", gates: "failure"),
      "a cancelled gate" => verdict("pull_request", gates: "cancelled"),
      "a failed install" => verdict("push", install: "failure"),
      "a cancelled install" => verdict("push", install: "cancelled"),
      "config failed" => verdict("push", config: "failure", gates: "skipped", install: "skipped"),
      "config skipped" => verdict("push", config: "skipped"),
      "install skipped on a push" => verdict("push", install: "skipped"),
      "install skipped on a pull request" => verdict("pull_request", install: "skipped"),
      "gates skipped on a push" => verdict("push", gates: "skipped"),
      "schedule: audit failed" => verdict("schedule", gates: "skipped", install: "skipped", audit: "failure"),
      "schedule: audit cancelled" => verdict("schedule", gates: "skipped", install: "skipped", audit: "cancelled"),
      "schedule: audit skipped" => verdict("schedule", gates: "skipped", install: "skipped", audit: "skipped"),
      "an unknown result" => verdict("push", gates: "neutral"),
    }
    fails.each { |name, (code, out)| assert_equal 1, code, "#{name} must fail: #{out}" }
    assert_match(/gates: failure/, fails["a failed gate"][1])
    assert_match(/install: skipped, but it had to run/, fails["install skipped on a push"][1])
    assert_match(/unknown result 'neutral'/, fails["an unknown result"][1])
  end

  def test_the_summary_refuses_an_unset_variable
    out, status = Open3.capture2e({ "CI_EVENT" => "push" }, SUMMARY)

    assert_equal 2, status.exitstatus
    assert_match(/CI_RESULT_CONFIG is not set/, out)
  end

  def test_the_summary_job_runs_the_script_with_the_needs_results
    step = jobs.fetch("ci").fetch("steps").last

    assert_equal "scripts/ci/summary", step.fetch("run")
    %w[config gates install audit].each do |j|
      assert_equal "${{ needs.#{j}.result }}", step.dig("env", "CI_RESULT_#{j.upcase}")
    end
    assert_equal "${{ github.event_name }}", step.dig("env", "CI_EVENT")
  end

  # ── scripts/ci/rootless-docker against stubs (sudo, docker, dpkg, id, the setup tool) on PATH ──

  ROOTLESS = File.join(ROOT, "scripts/ci/rootless-docker")
  DOCKER_FPR = "9DC858229FC7DD38854AE2D88D81803C0EBFCD88"

  # a fake machine under a tmp dir: ROOTLESS_FS_ROOT points the script's /etc and /run/user at it; each stub logs its argv
  def rootless_run(docker_security:, mirror: "none", args: [], systemctl_fail: false, setuptool_fail: false,
                   modprobe_fail: "", net_driver: true, no_unit_env: false, fpr: DOCKER_FPR, kernel_journal: "",
                   kernel_dmesg: "", **machine)
    Dir.mktmpdir("rootless") do |dir|
      bin = rootless_machine(dir, **machine)
      sockets = %w[bus docker.sock].map { UNIXServer.new(File.join(dir, "run/user/1234", _1)) }
      env = { "PATH" => "#{bin}:#{ENV.fetch('PATH')}", "ROOTLESS_FS_ROOT" => dir, "GITHUB_ENV" => File.join(dir, "env"),
              "LOG" => File.join(dir, "log"), "SECURITY" => docker_security, "HOME" => File.join(dir, "home"),
              "CI_REGISTRY_MIRROR" => mirror, "FPR" => fpr, "SYSTEMCTL_FAIL" => systemctl_fail ? "1" : "",
              "SETUPTOOL_FAIL" => setuptool_fail ? "1" : "", "NO_UNIT_ENV" => no_unit_env ? "1" : "",
              "MODPROBE_FAIL" => modprobe_fail,
              "NET_DRIVER" => net_driver ? "1" : "", "KERNEL_JOURNAL" => kernel_journal, "KERNEL_DMESG" => kernel_dmesg, }
      out, status = Open3.capture2e(env, ROOTLESS, *args)
      sockets.each(&:close)
      [status.exitstatus, out, rootless_files(dir), dir]
    end
  end

  def rootless_files(dir)
    read = ->(name) { File.exist?(File.join(dir, name)) ? File.read(File.join(dir, name)) : nil }
    files = { "env" => read.("env").to_s, "log" => read.("log").to_s, "docker.list" => read.("log.tee").to_s }
    files["daemon.json"] = read.("home/.config/docker/daemon.json") if read.("home/.config/docker/daemon.json")
    files["dropin"] = read.("home/.config/systemd/user/docker.service.d/busyyaks.conf")
    files
  end

  # the machine's files and the stubs on its PATH (dpkg says every package is missing: the apt step runs, through the
  # sudo stub); returns the stubs' dir
  def rootless_machine(dir, subuid: true, config: nil, dropin: nil, os: "ID=ubuntu\nVERSION_CODENAME=noble\n",
                       docker_source: false,
                       restrict: nil, profile: nil, stock: false)
    bin = File.join(dir, "bin")
    FileUtils.mkdir_p([bin, File.join(dir, "etc/apt/sources.list.d"), File.join(dir, "run/user/1234")])
    File.write(File.join(dir, "etc/subuid"), "ci:100000:65536\n") if subuid
    File.write(File.join(dir, "etc/subgid"), "ci:100000:65536\n")
    File.write(File.join(dir, "etc/os-release"), os)
    File.write(File.join(dir, "etc/apt/sources.list.d/x.list"), "deb https://download.docker.com/x\n") if docker_source
    if config
      FileUtils.mkdir_p(File.join(dir, "home/.config/docker"))
      File.write(File.join(dir, "home/.config/docker/daemon.json"), config)
    end
    if dropin
      FileUtils.mkdir_p(File.join(dir, "home/.config/systemd/user/docker.service.d"))
      File.write(File.join(dir, "home/.config/systemd/user/docker.service.d/busyyaks.conf"), dropin)
    end
    FileUtils.mkdir_p(File.join(dir, "proc"))
    File.write(File.join(dir, "proc/modules"),
               "nf_tables 438272 10132 - Live 0x0\nveth 45056 0 - Live 0x0\nsnd 1 2 - Live 0x0\n")
    if restrict
      FileUtils.mkdir_p(File.join(dir, "proc/sys/kernel"))
      File.write(File.join(dir, "proc/sys/kernel/apparmor_restrict_unprivileged_userns"), "#{restrict}\n")
    end
    rootless_profile(dir, bin, profile) if profile
    if stock
      FileUtils.mkdir_p(File.join(dir, "etc/apparmor.d"))
      File.write(File.join(dir, "etc/apparmor.d/rootlesskit"),
                 "abi <abi/4.0>,\nprofile rootlesskit #{File.realpath(bin)}/rootlesskit flags=(unconfined) {\n  userns,\n}\n")
    end
    rootless_stubs(bin)
    bin
  end

  # the AppArmor profile file the script derives from the rootlesskit path: `:own` = exactly what the script writes
  def rootless_profile(dir, bin, profile)
    FileUtils.mkdir_p(File.join(dir, "etc/apparmor.d"))
    name = "#{File.realpath(bin).delete_prefix('/').tr('/', '.')}.rootlesskit"
    profile = "abi <abi/4.0>,\ninclude <tunables/global>\n\n#{File.realpath(bin)}/rootlesskit flags=(unconfined) {\n  " \
              "userns,\n\n  include if exists <local/#{name}>\n}\n" if profile == :own
    File.write(File.join(dir, "etc/apparmor.d/#{name}"), profile)
  end

  def rootless_stubs(bin)
    stub(bin, "id", 'case "$1" in -u) echo 1234 ;; -un) echo ci ;; esac')
    stub(bin, "sudo", 'echo "sudo $*" >> "$LOG"; if [ "$1" = tee ]; then cat >> "$LOG.tee"; fi; ' \
                      'case "$1" in journalctl) printf %s "$KERNEL_JOURNAL" ;; dmesg) printf %s "$KERNEL_DMESG" ;; ' \
                      'aa-status) printf "%s\n" "   rootlesskit" "   unrelated" ;; esac; ' \
                      '[ "$1 $2" != "modprobe $MODPROBE_FAIL" ]')
    stub(bin, "ps", 'echo "ps $*" >> "$LOG"; echo "4242 rootlesskit (unconfined) /usr/bin/rootlesskit --net=slirp4netns"')
    stub(bin, "curl", 'echo "curl $*" >> "$LOG"; while [ "$#" -gt 0 ]; do [ "$1" = -o ] && echo KEY > "$2"; shift; done')
    stub(bin, "gpg", 'echo "fpr:::::::::$FPR:"')
    stub(bin, "dpkg", "exit 1")
    stub(bin, "slirp4netns", '[ -n "$NET_DRIVER" ] && echo "  --netns-type=TYPE"')
    stub(bin, "pasta", "exit 1")
    stub(bin, "dockerd-rootless-setuptool.sh", 'echo "setuptool $*" >> "$LOG"; [ -z "$SETUPTOOL_FAIL" ]')
    stub(bin, "rootlesskit", 'echo "rootlesskit $*" >> "$LOG"; echo "label: stub (unconfined)"')
    stub(bin, "journalctl", 'echo "journalctl $*" >> "$LOG"; echo "docker.service: exited, status=1/FAILURE"')
    stub(bin, "docker", 'echo "docker $*" >> "$LOG"; printf %s "$SECURITY"')
    stub(bin, "systemctl", 'echo "systemctl $*" >> "$LOG"; ' \
                           'case "$*" in *show*) [ -n "$NO_UNIT_ENV" ] || ' \
                           'echo "Environment=A=b DOCKERD_ROOTLESS_ROOTLESSKIT_DETACH_NETNS=false" ;; esac; ' \
                           '[ -z "$SYSTEMCTL_FAIL" ]')
  end

  def stub(bin, name, body)
    File.write(File.join(bin, name), "#!/usr/bin/env bash\n#{body}\n")
    File.chmod(0o755, File.join(bin, name))
  end

  def test_rootless_docker_installs_starts_the_user_manager_and_hands_its_daemon_to_the_job
    code, out, files, dir = rootless_run(docker_security: '["name=seccomp","name=rootless"]')

    assert_equal 0, code, out
    socket = "unix://#{dir}/run/user/1234/docker.sock"
    assert_equal ["DOCKER_HOST=#{socket}", "XDG_RUNTIME_DIR=#{dir}/run/user/1234",
                  "DBUS_SESSION_BUS_ADDRESS=unix:path=#{dir}/run/user/1234/bus",], files["env"].lines.map(&:chomp)
    log = files["log"]

    assert_includes log, "sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq " \
                         "uidmap dbus-user-session slirp4netns docker-ce-rootless-extras"
    assert_includes log, "sudo loginctl enable-linger ci"
    assert_includes log, "sudo systemctl start user@1234.service"
    assert_includes log, "setuptool install --force"
    assert_includes log, "docker info --format {{json .SecurityOptions}}"
    assert_operator log.index("enable-linger"), :<, log.index("setuptool"), "the user manager first, then the daemon"
  end

  # --force skips the setuptool's own prerequisite check; without slirp4netns / pasta dockerd runs in the host netns
  def test_rootless_docker_dies_naming_the_package_when_no_network_driver_is_usable
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', net_driver: false)

    assert_equal 1, code
    assert_match(/no rootless network driver: slirp4netns .* or pasta .*apt package slirp4netns/, out)
    refute_includes files["log"], "setuptool"
    assert_equal "", files["env"]
  end

  def test_rootless_docker_refuses_a_rootful_daemon_and_writes_nothing_to_the_job_env
    code, out, files, = rootless_run(docker_security: '["name=seccomp"]')

    assert_equal 1, code
    assert_match(/is not rootless \(security options: \["name=seccomp"\]\)/, out)
    assert_equal "", files["env"]
  end

  def test_rootless_docker_refuses_a_user_with_no_subordinate_ids
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', subuid: false)

    assert_equal 1, code
    assert_match(/no subordinate uid range for ci/, out)
    refute_includes files["log"], "setuptool"
  end

  # an image with Ubuntu's docker.io has no Docker apt repository: it is added (key checked) before docker-ce-rootless-extras
  def test_rootless_docker_adds_docker_s_apt_source_when_the_image_has_none
    code, out, files, = rootless_run(docker_security: '["name=rootless"]')

    assert_equal 0, code, out
    log = files["log"]

    assert_includes log, "curl -fsSL --proto =https --tlsv1.2 https://download.docker.com/linux/ubuntu/gpg -o"
    assert_includes log, "sudo install -m 0644"
    assert_includes log, "/etc/apt/keyrings/docker.asc"
    assert_includes log, "sudo tee /etc/apt/sources.list.d/docker.list"
    assert_equal "deb [signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu noble stable\n",
                 files["docker.list"]
    assert_operator log.index("docker.list"), :<, log.index("apt-get update"), "the source before apt-get update"
  end

  def test_rootless_docker_leaves_an_existing_docker_apt_source_alone
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', docker_source: true)

    assert_equal 0, code, out
    assert_match(/an apt source for download\.docker\.com exists/, out)
    refute_includes files["log"], "curl"
    refute_includes files["log"], "docker.list"
  end

  def test_rootless_docker_refuses_a_key_with_the_wrong_fingerprint_and_writes_nothing
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', fpr: "A" * 40)

    assert_equal 1, code
    assert_includes out, "fingerprint '#{'A' * 40}', not Docker's published #{DOCKER_FPR}"
    refute_includes files["log"], "keyrings"
    refute_includes files["log"], "apt-get"
    assert_equal "", files["docker.list"]
  end

  def test_rootless_docker_refuses_an_os_that_is_not_ubuntu_or_debian
    ["ID=fedora\nVERSION_CODENAME=\n", "ID=ubuntu\nVERSION_CODENAME=\n", "ID=ubuntu\nVERSION_CODENAME=\"no ble\"\n"]
      .each do |os|
      code, out, files, = rootless_run(docker_security: '["name=rootless"]', os: os)

      assert_equal 1, code, os
      assert_match(/os-release (ID is|VERSION_CODENAME is)/, out, os)
      refute_includes files["log"], "curl", os
    end
  end

  # the daemon's namespace cannot autoload modules: iptables-nft's nat chain and the bridge need them loaded first
  def test_rootless_docker_loads_the_kernel_modules_before_the_daemon_starts_and_prints_the_loaded_ones
    code, out, files, = rootless_run(docker_security: '["name=rootless"]')

    assert_equal 0, code, out
    modules = %w[nf_tables nft_compat nft_chain_nat nf_nat nf_conntrack xt_MASQUERADE xt_addrtype xt_conntrack xt_nat
                 bridge veth]
    log = files["log"]
    modules.each { assert_includes log, "sudo modprobe #{_1}\n" }
    assert_operator log.rindex("sudo modprobe"), :<, log.index("setuptool"), "every module before the daemon starts"
    assert_includes out, "  nf_tables 438272 10132"
    assert_includes out, "  veth 45056 0"
    refute_includes out, "snd 1 2", "only the modules asked for are printed"
  end

  def test_rootless_docker_dies_naming_a_module_modprobe_refuses
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', modprobe_fail: "nft_chain_nat")

    assert_equal 1, code
    assert_match(/modprobe nft_chain_nat failed/, out)
    refute_includes files["log"], "setuptool"
    assert_equal "", files["env"]
  end

  # Ubuntu 24.04 restricts userns: rootlesskit fails ("permission denied") until an AppArmor profile allows that binary
  def test_rootless_docker_writes_and_loads_the_apparmor_profile_when_userns_is_restricted
    code, out, files, dir = rootless_run(docker_security: '["name=rootless"]', restrict: 1)

    assert_equal 0, code, out
    name = "#{dir.delete_prefix('/').tr('/', '.')}.bin.rootlesskit"
    log = files["log"]

    assert_includes log, "sudo tee /etc/apparmor.d/#{name}"
    assert_includes log, "sudo apparmor_parser -r /etc/apparmor.d/#{name}"
    assert_operator log.index("apparmor_parser"), :<, log.index("setuptool"), "the profile before the daemon starts"
    assert_equal <<~PROFILE, files["docker.list"].lines.reject { _1.start_with?("deb ") }.join
      abi <abi/4.0>,
      include <tunables/global>

      #{dir}/bin/rootlesskit flags=(unconfined) {
        userns,

        include if exists <local/#{name}>
      }
    PROFILE
  end

  # Ubuntu 24.04 ships /etc/apparmor.d/rootlesskit for /usr/bin/rootlesskit: a second profile for the path is ambiguous
  def test_rootless_docker_writes_nothing_when_a_profile_already_attaches_the_rootlesskit_path
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', restrict: 1, stock: true)

    assert_equal 0, code, out
    assert_includes out, "/etc/apparmor.d/rootlesskit already attaches a profile"
    refute_includes files["log"], "sudo tee /etc/apparmor.d"
    refute_includes files["log"], "apparmor_parser"
  end

  def test_rootless_docker_removes_its_own_earlier_profile_when_a_stock_one_covers_the_path
    code, out, files, dir = rootless_run(docker_security: '["name=rootless"]', restrict: 1, stock: true, profile: :own)
    name = "#{dir.delete_prefix('/').tr('/', '.')}.bin.rootlesskit"

    assert_equal 0, code, out
    assert_includes out, "removing /etc/apparmor.d/#{name}"
    assert_includes files["log"], "sudo apparmor_parser -R /etc/apparmor.d/#{name}"
    assert_includes files["log"], "sudo rm -f /etc/apparmor.d/#{name}"
    assert_includes files["log"], "sudo apparmor_parser -r /etc/apparmor.d/rootlesskit"
  end

  def test_rootless_docker_writes_no_apparmor_profile_unless_userns_is_restricted
    [nil, 0].each do |restrict|
      code, out, files, = rootless_run(docker_security: '["name=rootless"]', restrict: restrict)

      assert_equal 0, code, out
      refute_includes files["log"], "apparmor", restrict.inspect
    end
  end

  def test_rootless_docker_keeps_an_existing_apparmor_profile_it_did_not_write
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', restrict: 1, profile: "# someone else's\n")

    assert_equal 1, code
    assert_match(/exists with other content: refusing to overwrite an AppArmor profile/, out)
    refute_includes files["log"], "setuptool"
  end

  # the unit's journal and status are the evidence for a daemon that does not start: printed, then the step still dies
  def test_rootless_docker_prints_the_units_journal_and_status_before_dying
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', setuptool_fail: true)

    assert_equal 1, code
    assert_includes files["log"], "journalctl --user -n 300 --no-pager -u docker.service"
    assert_includes files["log"], "systemctl --user status docker.service --no-pager"
    assert_includes files["log"], "systemctl --user cat docker.service"
    assert_includes out, "docker.service: exited, status=1/FAILURE"
    assert_match(/rootless-docker: dockerd-rootless-setuptool\.sh install failed/, out)
    assert_equal "", files["env"]
    code, out, files, = rootless_run(docker_security: '["name=seccomp"]')

    assert_equal 1, code
    assert_includes files["log"], "journalctl --user"
    assert_match(/is not rootless/, out)
  end

  # iptables got EPERM inside rootlesskit's namespace; the failure prints what names the culprit
  def test_rootless_docker_prints_the_kernel_denials_the_profiles_the_labels_and_a_probe_before_dying
    denial = "audit: apparmor=\"DENIED\" operation=\"capable\" name=\"slirp4netns\"\nunrelated line\n"
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', setuptool_fail: true, kernel_journal: denial)

    assert_equal 1, code
    assert_includes files["log"], "sudo journalctl -k --no-pager -n 200"
    refute_includes files["log"], "sudo dmesg", "journalctl -k had the denial: no dmesg"
    assert_includes out, 'apparmor="DENIED" operation="capable" name="slirp4netns"'
    refute_includes out, "unrelated line"
    assert_includes files["log"], "sudo aa-status"
    assert_includes out, "   rootlesskit\n"
    refute_includes out, "unrelated\n"
    assert_includes files["log"], "ps -ww -eo pid,label,args"
    assert_includes out, "4242 rootlesskit (unconfined)"
    assert_match(%r{rootlesskit --net=slirp4netns --copy-up=/etc --copy-up=/run sh -c .*iptables --wait -t nat -S},
                 files["log"])
    assert_includes out, "label: stub (unconfined)"
    assert_operator out.index("systemctl"), :<, out.index("kernel AppArmor denials"), "the unit first, then AppArmor"
    assert_match(/rootless-docker: dockerd-rootless-setuptool\.sh install failed/, out)
  end

  def test_rootless_docker_reads_dmesg_when_journalctl_k_has_no_denial_and_says_so_when_neither_does
    _, out, files, = rootless_run(docker_security: '["name=rootless"]', setuptool_fail: true,
                                  kernel_dmesg: "apparmor=\"AUDIT\" operation=\"userns_create\"\n")

    assert_includes files["log"], "sudo dmesg"
    assert_includes out, 'apparmor="AUDIT" operation="userns_create"'
    _, out, = rootless_run(docker_security: '["name=rootless"]', setuptool_fail: true)

    assert_includes out, "no AppArmor DENIED / AUDIT line in the kernel log"
  end

  # machine-run compares the daemon's `docker info` mirrors with CI_REGISTRY_MIRROR: the daemon gets that mirror, or none
  def test_rootless_docker_writes_the_registry_mirror_for_a_url_and_none_for_none
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', mirror: "https://mirror.example.test")

    assert_equal 0, code, out
    assert_equal({ "registry-mirrors" => ["https://mirror.example.test"] }, JSON.parse(files["daemon.json"]))
    assert_operator files["log"].index("sudo systemctl start"), :<, files["log"].index("setuptool"), "before the daemon starts"
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', mirror: "none")

    assert_equal 0, code, out
    refute files.key?("daemon.json"), "none writes no mirror"
  end

  def test_rootless_docker_refuses_an_unset_or_malformed_mirror_and_an_existing_daemon_config
    ["", "ftp://x", "mirror.example.test", %(https://x"y)].each do |mirror|
      code, out, files, = rootless_run(docker_security: '["name=rootless"]', mirror: mirror)

      assert_equal 1, code, mirror
      assert_match(/CI_REGISTRY_MIRROR/, out, mirror)
      refute_includes files["log"], "setuptool", mirror
    end
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', mirror: "https://m.example.test", config: "{}")

    assert_equal 1, code
    assert_match(/daemon.json exists: refusing to overwrite/, out)
    refute_includes files["log"], "setuptool"
  end

  # the job's teardown: reports what it did, never fails the job
  def test_rootless_docker_down_stops_the_unit_and_disables_linger_and_never_fails
    code, out, files, = rootless_run(docker_security: "", args: ["down"])

    assert_equal 0, code, out
    assert_match(/stopped the rootless docker unit of ci/, out)
    assert_match(/disabled linger for ci/, out)
    assert_includes files["log"], "systemctl --user disable --now docker.service"
    assert_includes files["log"], "sudo -n loginctl disable-linger ci"
    code, out, = rootless_run(docker_security: "", args: ["down"], systemctl_fail: true)

    assert_equal 0, code, "nothing to tear down is not a failure"
    assert_match(/no rootless docker unit of ci to stop/, out)
  end

  # a reused runner's next `up` refuses an existing daemon.json: down removes the one up wrote, and only that
  def test_rootless_docker_down_removes_the_daemon_json_up_wrote_and_keeps_any_other
    url = "https://mirror.example.test"
    mine = %({"registry-mirrors": ["#{url}"]}\n)
    code, out, files, dir = rootless_run(docker_security: "", args: ["down"], mirror: url, config: mine)

    assert_equal 0, code, out
    assert_match(/removed .*daemon\.json \(what up wrote for #{Regexp.escape(url)}\)/, out)
    refute files.key?("daemon.json")
    [[%({"registry-mirrors": ["#{url}"], "debug": true}\n), url], [mine, "https://other.example.test"],
     [mine, "none"], ["{}", url],].each do |content, mirror|
      code, out, files, = rootless_run(docker_security: "", args: ["down"], mirror: mirror, config: content)

      assert_equal 0, code, out
      assert_match(/kept .*daemon\.json/, out, "#{content} for #{mirror}")
      assert_equal content, files["daemon.json"], "#{content} for #{mirror} must stay"
    end
    code, out, = rootless_run(docker_security: "", args: ["down"], mirror: url)

    assert_equal 0, code
    assert_match(/no .*daemon\.json to remove/, out)
  end

  DROPIN = "[Service]\nEnvironment=DOCKERD_ROOTLESS_ROOTLESSKIT_DETACH_NETNS=false\n"

  # docker.io 29.1.3 cannot run iptables in rootlesskit's detached netns: every runner gets the switch off
  def test_rootless_docker_writes_the_detach_netns_drop_in_before_the_daemon_starts_and_checks_the_unit_env
    code, out, files, = rootless_run(docker_security: '["name=rootless"]')

    assert_equal 0, code, out
    assert_equal DROPIN, files["dropin"]
    log = files["log"]

    assert_operator log.index("systemctl --user daemon-reload"), :<, log.index("setuptool"), "reloaded before the start"
    assert_includes log, "systemctl --user show docker.service -p Environment"
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', no_unit_env: true)

    assert_equal 1, code
    assert_match(/environment lacks DOCKERD_ROOTLESS_ROOTLESSKIT_DETACH_NETNS=false/, out)
    assert_equal "", files["env"]
    assert_includes files["log"], "journalctl --user", "the unit's evidence is printed"
  end

  def test_rootless_docker_keeps_its_own_drop_in_and_refuses_a_foreign_one
    code, out, = rootless_run(docker_security: '["name=rootless"]', dropin: DROPIN)

    assert_equal 0, code, out
    code, out, files, = rootless_run(docker_security: '["name=rootless"]', dropin: "[Service]\nEnvironment=X=1\n")

    assert_equal 1, code
    assert_match(/busyyaks\.conf exists with other content: refusing to overwrite a unit drop-in/, out)
    refute_includes files["log"], "setuptool"
  end

  def test_rootless_docker_down_removes_the_drop_in_up_wrote_and_keeps_any_other
    code, out, files, = rootless_run(docker_security: "", args: ["down"], dropin: DROPIN)

    assert_equal 0, code, out
    assert_match(/removed .*busyyaks\.conf \(what up wrote\)/, out)
    assert_nil files["dropin"]
    code, out, files, = rootless_run(docker_security: "", args: ["down"], dropin: "[Service]\nEnvironment=X=1\n")

    assert_equal 0, code, out
    assert_match(/kept .*busyyaks\.conf/, out)
    assert_equal "[Service]\nEnvironment=X=1\n", files["dropin"]
  end

  def test_the_install_job_tears_the_daemon_down_always_after_its_stage_and_passes_the_mirror
    steps = jobs.fetch("install").fetch("steps")
    up = steps.find { _1["run"] == "scripts/ci/rootless-docker" }
    down = steps.find { _1["run"] == "scripts/ci/rootless-docker down" }

    assert_equal "${{ vars.CI_REGISTRY_MIRROR }}", up.dig("env", "CI_REGISTRY_MIRROR")
    assert_equal "${{ always() }}", down.fetch("if")
    assert_equal "${{ vars.CI_REGISTRY_MIRROR }}", down.dig("env", "CI_REGISTRY_MIRROR")
    assert_operator steps.index(down), :>, steps.index { _1["run"].to_s.include?("scripts/ci/test.sh") }
  end

  def test_fork_safety_read_only_token_actions_pinned_one_secret_only_for_the_audit_stage
    assert_equal({ "contents" => "read" }, WORKFLOW.fetch("permissions"))
    uses = File.read(WORKFLOW_PATH).scan(/uses:\s*(\S+)/).flatten
    refute_empty uses
    uses.each { |u| assert_match(/@[0-9a-f]{40}\z/, u, "#{u} is not pinned by commit SHA") }
    secrets = File.read(WORKFLOW_PATH).lines.grep_v(/^\s*#/).grep(/secrets\./)

    assert_equal 2, secrets.size
    secrets.each { |l| assert_includes l, "secrets.CI_GITHUB_READ_TOKEN" }
    assert_equal({ "contents" => "read", "issues" => "write" }, jobs.dig("alert", "permissions"))
    assert_includes jobs.dig("alert", "steps").last.fetch("run"), "scripts/ci/forge alert"
  end
end
