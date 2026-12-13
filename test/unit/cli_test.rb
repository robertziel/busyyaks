# frozen_string_literal: true

# Standalone (no test_helper, no app): `yaks` is a host program, and this file also runs on the oldest host Ruby it
# supports (scripts/ci/test.sh host).
require "minitest/autorun"
require "minitest/mock"
require "open3"
require "rbconfig"
require "fileutils"
require "json"
require "yaml"
require "socket"
require "stringio"
require "tmpdir"
require_relative "../../cli/yaks"
require_relative "../support/wait"

# cli/yaks.rb in-process: each command's exact argv, its output, its exit code and every refusal.
class CliTest < Minitest::Test
  CLI = Busyyaks::CLI

  # records every spawn; `which` finds the names in `tools`; `capture` answers from `answers` (argv prefix → [out, ok])
  class FakeRunner
    attr_reader :calls

    def initialize(tools: %w[docker git tmux claude systemctl xdg-open jq curl flock timeout], answers: {}, system: true)
      @tools = tools
      @answers = answers
      @system = system
      @calls = []
    end

    def which(name) = @tools.include?(name) ? "/usr/bin/#{name}" : nil

    def system(*argv)
      @calls << [:system, argv]
      @system
    end

    def capture(*argv)
      @calls << [:capture, argv]
      @answers.find { |prefix, _| argv.first(prefix.size) == prefix }&.last || ["", true]
    end

    def exec(*argv)
      @calls << [:exec, argv]
    end
  end

  # answers per path; raises Down for a path in `down`
  class FakeHttp
    attr_reader :calls

    def initialize(answers, down: [])
      @answers = answers
      @down = down
      @calls = []
    end

    def get(host, port, path, headers) = answer(:get, host, port, path, headers)

    def post(host, port, path, headers, body) = answer(:post, host, port, path, headers, body)

    def answer(*call)
      @calls << call
      raise CLI::Http::Down, "#{call[1]}:#{call[2]}: Connection refused" if @down.include?(call[3])

      @answers.fetch(call[3])
    end
  end

  ENV_FILE = <<~ENV
    PUBLIC_HOST=
    WEB_HOST_PORT=8080
    MCP_HOST=127.0.0.1
    MCP_HOST_PORT=8081
    MCP_TOKEN=secret-token
    LAUNCHER_RUN_DIR=%<run>s
    HOST_UID=%<uid>d
    HOST_GID=%<gid>d
    PROJECTS_ROOT=%<projects>s
  ENV

  # a checkout through its first start: what bin/setup + bin/setup check leave (doctor's first-start rows all ok)
  def setup
    @home = File.realpath(Dir.mktmpdir("yaks-home"))
    @run = File.join(@home, "run")
    @projects = File.join(@home, "projects")
    FileUtils.mkdir_p([@run, @projects, File.join(@home, "config"), File.join(@home, "data"), File.join(@home, "custom")])
    File.chmod(0o700, @run)
    write_env
    File.write(File.join(@home, "config/busyyaks.yml"), "roots: []\nagents: { collector: none }\n")
    File.write(File.join(@home, "config/kanban.yml"), "{}\n")
    File.write(File.join(@home, "docker-compose.yml"), "# ${IN_A_COMMENT:?}\nx: ${WEB_HOST_PORT:?} ${PROJECTS_ROOT:?}\n")
    @runner = FakeRunner.new
    @http = FakeHttp.new({ "/up" => [200, "ok"], "/mcp" => [200, JSON.generate(result: { tools: [{}, {}, {}] })] })
  end

  def teardown
    FileUtils.rm_rf(@home)
  end

  def env_text(**over) = format(ENV_FILE, { run: @run, uid: Process.uid, gid: Process.gid, projects: @projects }.merge(over))

  def write_env(**over) = File.write(File.join(@home, ".env"), env_text(**over))

  def yaks(*argv, os: "Linux", ruby: "3.4.1", env: { "PATH" => "/usr/bin", "DISPLAY" => ":0" }, cwd: @home)
    out = StringIO.new
    err = StringIO.new
    code = CLI.run(argv, home: @home, env: env, out: out, err: err, os: os, ruby: ruby,
                         runner: @runner, http: @http, cwd: cwd)
    [code, out.string, err.string]
  end

  def compose(*args) = ["docker", "compose", "--project-directory", @home, "-f", "#{@home}/docker-compose.yml", *args]

  # bin/yaks's own process loads only what cli/yaks.rb requires: a Time#iso8601 it calls needs `require "time"` there.
  # In-process the test runner has loaded it already, so this asks a fresh Ruby (card #573: `yaks update --check` raised
  # NoMethodError on a reader's host; the suite never saw it)
  # Each file that calls it is asked alone (cli/yaks loads them all, so one require would hide another's missing one).
  # Ruby 3.4 has Time#iso8601 in core, so the host stage's oldest Ruby (3.2) is where this bites.
  def test_bin_yaks_loads_the_stdlib_it_calls
    %w[cli/yaks cli/yaks/update lib/busyyaks/updates].each do |file|
      out, st = Open3.capture2e(RbConfig.ruby, "-e", <<~RUBY)
        require #{File.expand_path("../../#{file}", __dir__).dump}
        t = Time.at(0).utc
        puts [t.iso8601, Time.iso8601("1970-01-01T00:00:00Z").to_i].join(" ")
      RUBY
      assert st.success?, "#{file}: #{out}"
      assert_equal "1970-01-01T00:00:00Z 0\n", out, file
    end
  end

  def test_help_lists_every_command
    code, out, = yaks("help")
    assert_equal 0, code
    CLI::COMMANDS.each { |c, _| assert_includes out, "yaks #{c}" }
  end

  def test_usage_errors_exit_2_with_the_usage
    [[], ["bogus"], %w[server], %w[server bogus], %w[env], %w[panel extra], %w[panel --nope], %w[server status x],
     %w[server logs bogus], %w[server logs web mcp], %w[doctor x], %w[desktop], %w[desktop bogus],
     %w[desktop install], %w[desktop install --browser], %w[desktop uninstall x],].each do |argv|
      code, out, err = yaks(*argv)
      assert_equal 2, code, argv.inspect
      assert_empty out
      assert_includes err, "usage: yaks <command>", argv.inspect
    end
  end

  # the stack's commands: Linux only; help and desktop run on any Unix with a desktop
  def test_only_linux_and_a_new_enough_ruby
    code, _, err = yaks("panel", "--print", os: "Darwin")
    assert_equal 1, code
    assert_includes err, "busyyaks runs on Linux only"
    assert_includes err, "this is Darwin"
    %w[server env doctor].each { |c| assert_equal 1, yaks(c, os: "FreeBSD").first, c }
    assert_equal 0, yaks("help", os: "Darwin").first
    code, _, err = yaks("help", ruby: "3.1.9")
    assert_equal 1, code
    assert_includes err, "Ruby 3.1.9 is older than #{CLI::MIN_RUBY}"
    assert_empty @runner.calls
  end

  def test_env_prints_exports_and_refuses_a_missing_key
    code, out, = yaks("env", "WEB_HOST_PORT", "MCP_TOKEN")
    assert_equal 0, code
    assert_equal "export WEB_HOST_PORT='8080'\nexport MCP_TOKEN='secret-token'\n", out
    code, out, err = yaks("env", "PUBLIC_HOST")
    assert_equal 1, code
    assert_empty out
    assert_includes err, "missing or empty PUBLIC_HOST"
  end

  WORKFLOW = <<~YML
    columns: []
    transitions: []
    ci_required:
      Owner/Repo: [gates, "ci / build (ubuntu)", "CI / Tests (linux, arm64)"]
      gitea.example.test/acme/widget_mirror: ["ci / ci"]
  YML

  # a project's main checkout (a `.git` directory) holding its git-ignored workflow file
  def project(name = "proj", workflow: WORKFLOW)
    dir = File.join(@home, name)
    FileUtils.mkdir_p([File.join(dir, ".git"), File.join(dir, ".busyyaks"), File.join(dir, "src/deep")])
    File.write(File.join(dir, ".busyyaks/workflow.yml"), workflow) if workflow
    dir
  end

  # a LINKED worktree of it, as `git worktree add` leaves it: `.git` is a file naming <main>/.git/worktrees/<name>, whose
  # `commondir` names the main .git
  def linked_worktree(main, name = "wt")
    admin = File.join(main, ".git/worktrees", name)
    FileUtils.mkdir_p(admin)
    File.write(File.join(admin, "commondir"), "../..\n")
    dir = File.join(@home, "worktrees", name)
    FileUtils.mkdir_p(File.join(dir, "sub"))
    File.write(File.join(dir, ".git"), "gitdir: #{admin}\n")
    dir
  end

  def yaks_in(dir, *args) = yaks("ci", "required", *args, cwd: dir)

  # a merge tool's required checks = the `ci_required` of the project's workflow file (the approval
  # gate's list), one per line — a name may hold commas; repo names are case-insensitive
  def test_ci_required_prints_the_repo_list_from_the_projects_workflow_file
    dir = project
    code, out, = yaks_in(File.join(dir, "src/deep"), "owner/repo")
    assert_equal [0, "gates\nci / build (ubuntu)\nCI / Tests (linux, arm64)\n"], [code, out]
    assert_equal [0, "ci / ci\n"], yaks_in(dir, "Gitea.Example.test/Acme/Widget_Mirror").values_at(0, 1)
    assert_empty @runner.calls
  end

  def test_ci_required_refuses_a_repo_the_file_does_not_list_naming_the_file_and_the_key
    dir = project
    code, out, err = yaks_in(dir, "owner/other")
    assert_equal [1, ""], [code, out]
    assert_includes err, "#{dir}/.busyyaks/workflow.yml: ci_required does not list owner/other: " \
                         "add its required CI check(s) there"
  end

  # the file is git-ignored: it exists only in the main checkout, which a linked worktree leads to
  def test_ci_required_from_a_linked_worktree_reads_the_main_checkouts_file
    main = project
    wt = linked_worktree(main)
    refute_path_exists File.join(wt, ".busyyaks")
    code, out, = yaks_in(File.join(wt, "sub"), "owner/repo")
    assert_equal [0, "gates\nci / build (ubuntu)\nCI / Tests (linux, arm64)\n"], [code, out]
    code, _, err = yaks_in(wt, "owner/other")
    assert_equal 1, code
    assert_includes err, "#{main}/.busyyaks/workflow.yml: ci_required does not list owner/other"
  end

  def test_ci_required_refuses_what_it_cannot_read
    code, out, err = yaks_in(@home, "owner/repo")
    assert_equal [1, ""], [code, out]
    assert_includes err, "not inside a git checkout"
    none = project("nofile", workflow: nil)
    _, _, err = yaks_in(none, "owner/repo")
    assert_includes err, "no .busyyaks/workflow.yml at #{none}/.busyyaks/workflow.yml"
    assert_includes err, "ci_required key"
    {
      "no ci_required key" => ["columns: []\ntransitions: []\n", "ci_required does not list owner/repo"],
      "not YAML" => ["ci_required: [\n", "is not valid YAML"],
      "not a mapping" => ["- a\n", "is not a mapping"],
      "a github.com host" => ["ci_required: { github.com/o/r: [ci] }\n", "a github.com repo is owner/name, with no host"],
      "an empty list" => ["ci_required: { owner/repo: [] }\n", "must be a non-empty list"],
      "a duplicate repo" => ["ci_required: { owner/repo: [a], Owner/Repo: [a] }\n", "lists Owner/Repo twice"],
    }.each do |what, (text, want)|
      _, _, err = yaks_in(project("bad", workflow: text), "owner/repo")
      assert_includes err, want, what
      FileUtils.rm_rf(File.join(@home, "bad"))
    end
  end

  def test_ci_required_refuses_a_symlinked_file_or_directory_and_an_oversized_one
    dir = project("linky")
    real = File.join(@home, "real.yml")
    FileUtils.mv(File.join(dir, ".busyyaks/workflow.yml"), real)
    File.symlink(real, File.join(dir, ".busyyaks/workflow.yml"))
    _, _, err = yaks_in(dir, "owner/repo")
    assert_includes err, "workflow.yml is a symlink: not read"
    other = project("linky2")
    FileUtils.rm_rf(File.join(other, ".busyyaks"))
    File.symlink(@home, File.join(other, ".busyyaks"))
    _, _, err = yaks_in(other, "owner/repo")
    assert_includes err, ".busyyaks is a symlink: not read"
    big = project("big", workflow: "#" * (257 * 1024))
    _, _, err = yaks_in(big, "owner/repo")
    assert_includes err, "is over 262144 bytes"
  end

  def test_ci_required_usage_errors
    assert_equal 2, yaks("ci", "status").first
    assert_equal 2, yaks("ci", "required").first
    assert_equal 2, yaks("ci", "required", "a/b", "extra").first
  end

  def test_a_missing_or_malformed_env_is_refused
    File.write(File.join(@home, ".env"), "A=$B\n")
    code, _, err = yaks("panel", "--print")
    assert_equal 1, code
    assert_includes err, "variable interpolation is not supported"
    File.delete(File.join(@home, ".env"))
    code, _, err = yaks("env", "A")
    assert_equal 1, code
    assert_includes err, "no .env at #{@home}/.env"
  end

  def test_panel_opens_the_dashboard_origin
    code, out, = yaks("panel")
    assert_equal 0, code
    assert_empty out
    assert_equal [[:system, ["xdg-open", "http://127.0.0.1:8080"]]], @runner.calls
  end

  # over ssh / in tmux: refused at once, naming why and the URL; --print still works there
  def test_panel_needs_a_graphical_session
    code, out, err = yaks("panel", env: { "PATH" => "/usr/bin" })
    assert_equal [1, ""], [code, out]
    assert_includes err, "no graphical session here (DISPLAY and WAYLAND_DISPLAY are unset)"
    assert_includes err, "yaks panel --print for the URL (http://127.0.0.1:8080)"
    assert_empty @runner.calls, "xdg-open is not tried"
    assert_equal 0, yaks("panel", env: { "PATH" => "/usr/bin", "WAYLAND_DISPLAY" => "wayland-0" }).first
    assert_equal [[:system, ["xdg-open", "http://127.0.0.1:8080"]]], @runner.calls
    assert_equal [0, "http://127.0.0.1:8080\n"], yaks("panel", "--print", env: { "PATH" => "/usr/bin" }).first(2)
  end

  def test_panel_print_uses_the_public_host
    File.write(File.join(@home, ".env"), env_text.sub("PUBLIC_HOST=", "PUBLIC_HOST=dash.example.com"))
    code, out, = yaks("panel", "--print")
    assert_equal 0, code
    assert_equal "https://dash.example.com\n", out
    assert_empty @runner.calls
  end

  def test_panel_fails_when_the_opener_fails_or_the_url_is_malformed
    @runner = FakeRunner.new(system: false)
    code, _, err = yaks("panel")
    assert_equal 1, code
    assert_includes err, "xdg-open failed to open http://127.0.0.1:8080"
    File.write(File.join(@home, ".env"), env_text.sub("WEB_HOST_PORT=8080", "WEB_HOST_PORT=0"))
    code, _, err = yaks("panel", "--print")
    assert_equal 1, code
    assert_includes err, 'WEB_HOST_PORT="0" is not a port'
  end

  # `yaks desktop`: an Applications entry opening a window of its own — the server chooser
  def desktop_env = { "PATH" => "/usr/bin", "HOME" => @home }
  def chooser(exe) = "#{RbConfig.ruby} #{@home}/bin/yaks desktop open --browser #{exe}"
  def entry_file = File.join(@home, ".local/share/applications/busyyaks.desktop")

  def with_icon
    FileUtils.mkdir_p(File.join(@home, "public/static"))
    File.write(File.join(@home, "public/static/icon-512.png"), "png")
  end

  def test_desktop_install_writes_the_entry_and_uninstall_removes_it
    with_icon
    @runner = FakeRunner.new(tools: %w[google-chrome])
    code, out, = yaks("desktop", "install", "--browser", "google-chrome", env: desktop_env)
    assert_equal 0, code
    assert_includes out, "installed #{entry_file}"
    body = File.read(entry_file)
    assert_includes body, "[Desktop Entry]\nType=Application\nName=busyyaks\n"
    assert_includes body, "\nExec=#{chooser('/usr/bin/google-chrome')}\n"
    assert_includes body, "\nIcon=#{@home}/public/static/icon-512.png\n"
    assert_includes body, "\nTerminal=false\n"
    assert_includes body, "\nX-Busyyaks-Checkout=#{@home}\n"
    assert_empty @runner.calls, "nothing spawned: the browser is only found on PATH"
    assert_equal 0, yaks("desktop", "install", "--browser", "google-chrome", env: desktop_env).first, "reinstall"
    code, out, = yaks("desktop", "uninstall", env: desktop_env)
    assert_equal [0, "removed #{entry_file}\n"], [code, out]
    refute File.exist?(entry_file)
    code, _, err = yaks("desktop", "uninstall", env: desktop_env)
    assert_equal 1, code
    assert_includes err, "not installed: no #{entry_file}"
  end

  # the entry needs no .env: the chooser reads it (Local) each time it opens, a laptop with no stack still lists servers
  def test_desktop_install_needs_no_local_stack
    with_icon
    @runner = FakeRunner.new(tools: %w[chromium])
    FileUtils.rm_f(File.join(@home, ".env"))
    assert_equal 0, yaks("desktop", "install", "--browser", "chromium", env: desktop_env).first
    assert_includes File.read(entry_file), "Exec=#{chooser('/usr/bin/chromium')}\n"
  end

  def test_desktop_install_refusals
    @runner = FakeRunner.new(tools: %w[google-chrome firefox])
    code, _, err = yaks("desktop", "install", "--browser", "firefox", env: desktop_env)
    assert_equal 1, code
    assert_includes err, "--browser firefox: not a Chromium-family browser"
    code, _, err = yaks("desktop", "install", "--browser", "chromium", env: desktop_env)
    assert_equal 1, code
    assert_includes err, "chromium not on PATH"
    code, _, err = yaks("desktop", "install", "--browser", "google-chrome", env: desktop_env)
    assert_equal 1, code
    assert_includes err, "public/static/icon-512.png missing"
    with_icon
    code, _, err = yaks("desktop", "install", "--browser", "google-chrome", env: { "PATH" => "/usr/bin" })
    assert_equal 1, code
    assert_includes err, "HOME is not set"
    refute File.exist?(entry_file)
  end

  # an entry that is not this checkout's is never overwritten or removed
  def test_desktop_leaves_a_foreign_entry_alone
    with_icon
    @runner = FakeRunner.new(tools: %w[google-chrome])
    FileUtils.mkdir_p(File.dirname(entry_file))
    File.write(entry_file, "[Desktop Entry]\nName=other\n")
    code, _, err = yaks("desktop", "install", "--browser", "google-chrome", env: desktop_env)
    assert_equal 1, code
    assert_includes err, "is not this checkout's entry (no X-Busyyaks-Checkout): left as is"
    File.write(entry_file, "[Desktop Entry]\nX-Busyyaks-Checkout=/srv/other\n")
    code, _, err = yaks("desktop", "uninstall", env: desktop_env)
    assert_equal 1, code
    assert_includes err, "X-Busyyaks-Checkout=/srv/other"
    assert_equal "[Desktop Entry]\nX-Busyyaks-Checkout=/srv/other\n", File.read(entry_file)
  end

  # macOS: ~/Applications/busyyaks.app, a bundle that execs the browser app's binary with --app=<url>
  def mac_browser(app = "Google Chrome", script: "#!/bin/sh\nexit 0\n")
    exe = File.join(@home, "Applications/#{app}.app/Contents/MacOS/#{app}")
    FileUtils.mkdir_p(File.dirname(exe))
    File.write(exe, script)
    File.chmod(0o755, exe)
    exe
  end

  def bundle = File.join(@home, "Applications/busyyaks.app")

  def test_desktop_install_on_macos_writes_an_app_bundle
    with_icon
    exe = mac_browser
    code, out, = yaks("desktop", "install", "--browser", "google-chrome", os: "Darwin", env: desktop_env)
    assert_equal 0, code
    assert_includes out, "installed #{bundle}"
    plist = File.read(File.join(bundle, "Contents/Info.plist"))
    { "CFBundleExecutable" => "busyyaks", "CFBundleIconFile" => "busyyaks.icns", "CFBundlePackageType" => "APPL",
      "CFBundleName" => "busyyaks", "BusyyaksCheckout" => @home, }.each do |k, v|
      assert_match %r{<key>#{k}</key>\s*<string>#{Regexp.escape(v)}</string>}, plist, k
    end
    icns = File.binread(File.join(bundle, "Contents/Resources/busyyaks.icns"))
    head = [icns[0, 4], icns[4, 4].unpack1("N"), icns[8, 4], icns[12, 4].unpack1("N")]
    assert_equal ["icns", icns.bytesize, "ic09", 3 + 8], head
    assert_equal "png", icns[16..]
    launcher = File.join(bundle, "Contents/MacOS/busyyaks")
    assert File.executable?(launcher)
    want = [RbConfig.ruby, "#{@home}/bin/yaks", "desktop", "open", "--browser", exe].map { "'#{_1}'" }.join(" ")
    assert_equal "#!/bin/sh\nexec #{want}\n", File.read(launcher)
    assert_equal 0, yaks("desktop", "install", "--browser", "google-chrome", os: "Darwin", env: desktop_env).first
    code, out, = yaks("desktop", "uninstall", os: "Darwin", env: desktop_env)
    assert_equal [0, "removed #{bundle}\n"], [code, out]
    refute File.exist?(bundle)
  end

  def test_desktop_on_macos_refusals
    with_icon
    code, _, err = yaks("desktop", "install", "--browser", "google-chrome", os: "Darwin", env: desktop_env)
    assert_equal 1, code
    assert_includes err, "Google Chrome.app not found in /Applications or #{@home}/Applications"
    code, _, err = yaks("desktop", "install", "--browser", "chromium-browser", os: "Darwin", env: desktop_env)
    assert_equal 1, code
    assert_includes err, "not a Chromium-family browser here (google-chrome, chromium, microsoft-edge"
    mac_browser("Microsoft Edge")
    FileUtils.mkdir_p(File.join(bundle, "Contents"))
    File.write(File.join(bundle, "Contents/Info.plist"), "<key>BusyyaksCheckout</key><string>/srv/a &amp; b</string>")
    code, _, err = yaks("desktop", "install", "--browser", "microsoft-edge", os: "Darwin", env: desktop_env)
    assert_equal 1, code
    assert_includes err, "is not this checkout's entry (BusyyaksCheckout=/srv/a & b): left as is"
    assert_equal 1, yaks("desktop", "uninstall", os: "Darwin", env: desktop_env).first
    assert File.exist?(File.join(bundle, "Contents/Info.plist")), "a foreign bundle is left as is"
  end

  # a symlink at the entry or the bundle path is never written or deleted through (dangling or not)
  def test_desktop_refuses_a_symlink_at_its_path
    with_icon
    @runner = FakeRunner.new(tools: %w[chromium])
    target = File.join(@home, "elsewhere.desktop")
    FileUtils.mkdir_p(File.dirname(entry_file))
    File.symlink(target, entry_file)
    code, _, err = yaks("desktop", "install", "--browser", "chromium", env: desktop_env)
    assert_equal 1, code
    assert_includes err, "#{entry_file} is a symlink: left as is"
    refute File.exist?(target), "nothing written through the link"
    assert_equal 1, yaks("desktop", "uninstall", env: desktop_env).first
    assert File.symlink?(entry_file)
    mac_browser
    FileUtils.mkdir_p(File.join(@home, "real.app"))
    File.symlink(File.join(@home, "real.app"), bundle)
    code, _, err = yaks("desktop", "uninstall", os: "Darwin", env: desktop_env)
    assert_equal 1, code
    assert_includes err, "#{bundle} is a symlink"
    assert File.directory?(File.join(@home, "real.app"))
  end

  # a failure while the new bundle is built leaves the installed one whole, and no build dir behind
  def test_desktop_macos_reinstall_failure_keeps_the_old_bundle
    with_icon
    mac_browser
    assert_equal 0, yaks("desktop", "install", "--browser", "google-chrome", os: "Darwin", env: desktop_env).first
    before = File.read(File.join(bundle, "Contents/MacOS/busyyaks"))
    CLI::Desktop.stub(:icns, ->(_) { raise IOError, "disk full" }) do
      assert_raises(IOError) { yaks("desktop", "install", "--browser", "google-chrome", os: "Darwin", env: desktop_env) }
    end
    assert_equal before, File.read(File.join(bundle, "Contents/MacOS/busyyaks"))
    assert_equal ["Google Chrome.app", "busyyaks.app"], Dir.children(File.join(@home, "Applications")).sort
  end

  # an unknown command is a usage error everywhere; only the stack's commands are Linux-only
  def test_unknown_command_is_usage_on_any_os
    code, _, err = yaks("bogus", os: "Darwin")
    assert_equal 2, code
    assert_includes err, "unknown command"
  end

  def test_desktop_runs_on_the_bsds_as_xdg_and_refuses_other_systems
    with_icon
    @runner = FakeRunner.new(tools: %w[chromium])
    assert_equal 0, yaks("desktop", "install", "--browser", "chromium", os: "FreeBSD", env: desktop_env).first
    assert File.file?(entry_file)
    code, _, err = yaks("desktop", "install", "--browser", "chromium", os: "SunOS", env: desktop_env)
    assert_equal 1, code
    assert_includes err, "yaks desktop runs on Linux, FreeBSD, OpenBSD, NetBSD, DragonFly, Darwin (macOS); this is SunOS"
  end

  def test_macos_values_are_escaped
    d = CLI::Desktop
    assert_equal %q('/Apps/it'\''s') , d.sh("/Apps/it's")
    assert_includes d.info_plist(%q(/h/<a> & "b")), "<string>/h/&lt;a&gt; &amp; &quot;b&quot;</string>"
    assert_equal %q(/h/<a> & "b'), d.xml_unescape("/h/&lt;a&gt; &amp; &quot;b&apos;")
    assert_raises(CLI::Refused) { d.sh("a\nb") }
  end

  # a checkout path with a space, a quote, a % and a backslash: quoted and escaped per the Desktop Entry spec
  def test_desktop_entry_escapes_values
    d = CLI::Desktop
    assert_equal "/usr/bin/chromium", d.exec_arg("/usr/bin/chromium")
    assert_equal %q("/opt/my \"b\" \$x"), d.exec_arg(%q(/opt/my "b" $x))
    body = d.entry(["/opt/my chrome", "--browser", "/x"], "/home/a b/i%.png", "/home/a\\b")
    assert_includes body, %q(Exec="/opt/my chrome" --browser /x) + "\n"
    assert_includes body, "Icon=/home/a b/i%.png\n"
    assert_includes body, "X-Busyyaks-Checkout=/home/a\\\\b\n"
    assert_equal "/home/a\\b", d.unescape("/home/a\\\\b")
    assert_includes d.entry(["/x/100%", "open"], "/i", "/h"), "Exec=/x/100%% open\n"
    assert_raises(CLI::Refused) { d.string("a\nb") }
  end

  def test_server_logs_execs_compose_logs
    assert_equal 0, yaks("server", "logs").first
    assert_equal 0, yaks("server", "logs", "-f", "web").first
    assert_equal 0, yaks("server", "logs", "postgres").first
    assert_equal [[:exec, compose("logs")], [:exec, compose("logs", "--follow", "web")],
                  [:exec, compose("logs", "postgres")],], @runner.calls
  end

  def test_server_status_all_up
    sock = UNIXServer.new(File.join(@run, "launcher.sock"))
    @runner = FakeRunner.new(answers: { compose("ps") => ["web\nmcp\nscanner\ngithub\nnotifier\nwriter\n", true],
                                        %w[systemctl --user is-active] => ["active\n", true], })
    code, out, = yaks("server", "status")
    assert_equal 0, code, out
    assert_match(/^ok    web\s+running$/, out)
    assert_match(%r{^ok    web /up\s+HTTP 200$}, out)
    assert_match(%r{^ok    mcp tools/list\s+3 tools$}, out)
    assert_match(/^ok    busyyaks-launcher.service\s+active$/, out)
    assert_match(%r{^ok    launcher socket\s+#{Regexp.escape(@run)}/launcher.sock$}, out)
    assert_includes @runner.calls, [:capture, compose("ps", "--services", "--status", "running")]
    get, post = @http.calls
    assert_equal [:get, "127.0.0.1", "8080", "/up", { "Host" => "127.0.0.1:8080" }], get
    assert_equal ["127.0.0.1", "8081", "/mcp"], post[1, 3]
    assert_equal "Bearer secret-token", post[4].fetch("Authorization")
    assert_equal "tools/list", JSON.parse(post[5]).fetch("method")
  ensure
    sock&.close
  end

  def test_server_status_reports_each_failure_and_exits_1
    @runner = FakeRunner.new(answers: { compose("ps") => ["web\n", true],
                                        %w[systemctl --user is-active] => ["inactive\n", false], })
    @http = FakeHttp.new({ "/mcp" => [401, "bearer token required"] }, down: ["/up"])
    code, out, = yaks("server", "status")
    assert_equal 1, code
    assert_match(/^ok    web\s+running$/, out)
    assert_match(/^FAIL  mcp\s+not running$/, out)
    assert_match(%r{^FAIL  web /up\s+127.0.0.1:8080: Connection refused$}, out)
    assert_match(%r{^FAIL  mcp tools/list\s+HTTP 401$}, out)
    assert_match(/^FAIL  busyyaks-launcher.service\s+inactive$/, out)
    assert_match(/^FAIL  launcher socket\s+.*launcher.sock: no socket$/, out)
  end

  def test_server_status_when_compose_fails_or_mcp_answers_garbage
    @runner = FakeRunner.new(answers: { compose("ps") => ["", false], %w[systemctl] => ["", false] })
    @http = FakeHttp.new({ "/up" => [200, ""], "/mcp" => [200, "<html>"] })
    code, out, = yaks("server", "status")
    assert_equal 1, code
    assert_match(/^FAIL  compose\s+docker compose ps failed$/, out)
    assert_match(%r{^FAIL  mcp tools/list\s+the answer is not JSON$}, out)
    assert_match(/^FAIL  busyyaks-launcher.service\s+systemctl --user is-active failed$/, out)
    @http = FakeHttp.new({ "/up" => [200, ""], "/mcp" => [200, "{}"] })
    _, out, = yaks("server", "status")
    assert_match(%r{^FAIL  mcp tools/list\s+no tools in the answer$}, out)
    %w[[] null 7].each do |json|
      @http = FakeHttp.new({ "/up" => [200, ""], "/mcp" => [200, json] })
      code, out, err = yaks("server", "status")
      assert_equal [1, ""], [code, err], json
      assert_match(%r{^FAIL  mcp tools/list\s+the answer is not a JSON object$}, out, json)
    end
    @http = FakeHttp.new({}, down: ["/up", "/mcp"])
    _, out, = yaks("server", "status")
    assert_match(%r{^FAIL  mcp tools/list\s+127.0.0.1:8081: Connection refused$}, out)
  end

  # a port that is not one, or an MCP_HOST off loopback (the bearer would leave the box): refused before any request
  def test_server_status_refuses_malformed_ports_and_a_non_loopback_mcp_host
    { "WEB_HOST_PORT=8080" => "WEB_HOST_PORT=abc", "MCP_HOST_PORT=8081" => "MCP_HOST_PORT=99999" }.each do |from, to|
      File.write(File.join(@home, ".env"), env_text.sub(from, to))
      code, out, err = yaks("server", "status")
      assert_equal [1, ""], [code, out], to
      key, value = to.split("=")
      assert_includes err, "yaks: .env: #{key} must be a port number 1-65535 (got #{value.inspect})"
    end
    File.write(File.join(@home, ".env"), env_text.sub("MCP_HOST=127.0.0.1", "MCP_HOST=10.0.0.5"))
    code, _, err = yaks("server", "status")
    assert_equal 1, code
    assert_includes err, "yaks: .env: MCP_HOST must be an IPv4 loopback address"
    assert_empty @http.calls, "nothing was sent"
  end

  def test_server_status_needs_its_env_keys
    File.write(File.join(@home, ".env"), "WEB_HOST_PORT=8080\n")
    code, _, err = yaks("server", "status")
    assert_equal 1, code
    assert_includes err, ".env: missing or empty MCP_HOST, MCP_HOST_PORT, MCP_TOKEN, LAUNCHER_RUN_DIR"
  end

  def test_doctor_all_found
    @runner = FakeRunner.new(answers: { %w[docker compose version] => ["2.32.4\n", true] })
    code, out, = yaks("doctor")
    assert_equal 0, code, out
    assert_match(%r{^ok    docker\s+/usr/bin/docker\s+the stack}, out)
    assert_match(/^ok    docker compose\s+2.32.4\s/, out)
    assert_match(/^ok    systemd --user\s+running\s/, out)
    assert_match(/^ok    ruby\s+3.4.1 \(>= #{CLI::MIN_RUBY}\)/, out)
    refute_match(/^\S+\s+jq\s/, out, "no daily_report_runners: its tools are not asked")
    assert_match(%r{^ok    graphical session\s+DISPLAY / WAYLAND_DISPLAY set\s+yaks panel$}, out)
    assert_match(/^ok    \.env\s+the 2 keys compose requires set\s+the first start \(bin\/setup check\)$/, out)
    assert_match(%r{^ok    config/kanban.yml\s+present\s}, out)
    assert_match(/^ok    HOST_UID:HOST_GID\s+#{Process.uid}:#{Process.gid} \(you\)\s/, out)
    assert_match(/^ok    PROJECTS_ROOT\s+#{Regexp.escape(@projects)}\s/, out)
    assert_match(%r{^ok    \./data\s+#{Regexp.escape(@home)}/data\s}, out)
    assert_match(%r{^ok    \./custom\s+#{Regexp.escape(@home)}/custom\s}, out)
    assert_match(/^ok    LAUNCHER_RUN_DIR\s+#{Regexp.escape(@run)}\s/, out)
  end

  # every first-start check bin/setup check makes is a doctor row naming what is wrong
  def test_doctor_names_each_first_start_problem
    @runner = FakeRunner.new(answers: { %w[docker compose version] => ["2.32.4\n", true] })
    File.write(File.join(@home, "docker-compose.yml"), "x: ${WEB_HOST_PORT:?} ${GITHUB_TOKEN:?} ${LAUNCHER_RUN_DIR:?}\n")
    File.symlink(@projects, link = File.join(@home, "projects-link"))
    write_env(uid: Process.uid + 1, projects: link)
    File.chmod(0o755, @run)
    FileUtils.rm_rf([File.join(@home, "data"), File.join(@home, "custom")])
    File.delete(File.join(@home, "config/kanban.yml"))
    code, out, = yaks("doctor")
    assert_equal 1, code
    assert_match(/^FAIL  \.env\s+empty: GITHUB_TOKEN\s/, out)
    assert_match(%r{^FAIL  config/kanban.yml\s+missing: bin/setup\s}, out)
    assert_match(/^FAIL  HOST_UID:HOST_GID\s+#{Process.uid + 1}:#{Process.gid}, you are #{Process.uid}:#{Process.gid}\s/, out)
    assert_match(/^FAIL  PROJECTS_ROOT\s+#{Regexp.escape(link)} is not its real path: write #{Regexp.escape(@projects)}\s/, out)
    assert_match(%r{^FAIL  \./data\s+#{Regexp.escape(@home)}/data: missing \(bin/setup check creates it\)\s}, out)
    assert_match(%r{^FAIL  \./custom\s+#{Regexp.escape(@home)}/custom: missing \(bin/setup check creates it\)\s}, out)
    owned = "#{Regexp.escape(@run)} is owned by uid #{Process.uid}, not HOST_UID #{Process.uid + 1}"
    assert_match(/^FAIL  LAUNCHER_RUN_DIR\s+#{owned}\s/, out)
    write_env
    _, out, = yaks("doctor")
    assert_match(/^FAIL  LAUNCHER_RUN_DIR\s+#{Regexp.escape(@run)} has mode 755, not 700\s/, out)
    File.delete(File.join(@home, ".env"))
    code, out, = yaks("doctor")
    assert_equal 1, code
    assert_match(%r{^FAIL  \.env\s+no \.env at #{Regexp.escape(@home)}/\.env: bin/setup\s}, out)
    refute_match(/^\S+\s+PROJECTS_ROOT\s/, out, "no .env: the rows that read it are not asked")
  end

  # yaks panel's needs are optional: a server without a desktop passes doctor
  def test_doctor_on_a_headless_server_passes_with_panel_marked_missing
    @runner = FakeRunner.new(tools: %w[docker git tmux claude systemctl],
                             answers: { %w[docker compose version] => ["2.32.4\n", true] })
    code, out, = yaks("doctor", env: { "PATH" => "/usr/bin" })
    assert_equal 0, code, out
    assert_match(/^miss  xdg-open\s+not on PATH\s+yaks panel$/, out)
    assert_match(%r{^miss  graphical session\s+none \(ssh / tmux\): yaks panel --print\s+yaks panel$}, out)
  end

  def test_doctor_names_what_is_missing
    File.write(File.join(@home, "config/busyyaks.yml"), "daily_report_runners: []\n")
    @runner = FakeRunner.new(tools: %w[git tmux claude], answers: {})
    code, out, = yaks("doctor")
    assert_equal 1, code
    assert_match(/^FAIL  docker\s+not on PATH\s+the stack/, out)
    assert_match(/^FAIL  docker compose\s+the compose plugin is missing/, out)
    assert_match(/^FAIL  systemd --user\s+no user manager/, out)
    assert_match(/^FAIL  jq\s+not on PATH\s+the daily report$/, out)
    assert_match(%r{^ok    git\s+/usr/bin/git}, out)
  end

  # the daily report's settings live in the database; a config still holding them is refused at boot
  def test_doctor_fails_a_config_with_the_moved_daily_report_block
    @runner = FakeRunner.new(answers: { %w[docker compose version] => ["2.32.4\n", true] })
    File.write(File.join(@home, "config/busyyaks.yml"), "daily_report: {}\ndaily_report_runners: []\n")
    code, out, = yaks("doctor")
    assert_equal 1, code
    assert_match(%r{^FAIL  config/busyyaks.yml\s+daily_report moved to Settings → Daily report}, out)
    refute_match(/^\S+\s+jq\s/, out, "a refused config: the daily tools are not asked")
  end

  # a config the user cannot read (EACCES) is a FAIL row, never a backtrace
  def test_doctor_reports_a_config_it_cannot_open_as_a_row
    @runner = FakeRunner.new(answers: { %w[docker compose version] => ["2.32.4\n", true] })
    File.write(File.join(@home, "config/busyyaks.yml"), "daily_report_runners: []\n")
    YAML.stub(:safe_load_file, ->(*) { raise Errno::EACCES, "config/busyyaks.yml" }) do
      code, out, err = yaks("doctor")
      assert_equal [1, ""], [code, err]
      assert_match(%r{^FAIL  config/busyyaks.yml\s+Permission denied}, out)
      assert_match(/^ok    ruby\s/, out, "the other rows are still reported")
    end
  end

  def test_doctor_reports_an_unreadable_or_missing_config_as_a_row
    @runner = FakeRunner.new(answers: { %w[docker compose version] => ["2.32.4\n", true] })
    File.write(File.join(@home, "config/busyyaks.yml"), "daily_report_runners: [\n")
    code, out, err = yaks("doctor")
    assert_equal [1, ""], [code, err]
    assert_match(%r{^FAIL  config/busyyaks.yml\s+\(.*\): did not find expected node content}, out)
    assert_match(%r{^ok    docker\s+/usr/bin/docker}, out, "the other rows are still reported")
    refute_match(/^\S+\s+jq\s/, out, "an unreadable config: the daily tools are not asked")
    File.delete(File.join(@home, "config/busyyaks.yml"))
    code, out, = yaks("doctor")
    assert_equal 1, code
    assert_match(%r{^FAIL  config/busyyaks.yml\s+missing: cp config/busyyaks.example.yml config/busyyaks.yml}, out)
    assert_match(/^ok    ruby\s/, out)
  end

  # the agent-session collector (card #479): none is ok; named paths need a fresh snapshot + the socket; the row says
  # whether busyyaks's unit runs (another collector may write the same paths)
  def test_doctor_checks_the_agent_collector
    @runner = FakeRunner.new(answers: { %w[docker compose version] => ["2.32.4\n", true] })
    code, out, = yaks("doctor")
    assert_equal 0, code, out
    assert_match(/^ok    agent collector\s+none: the agents sidebar is off\s+the agents sidebar/, out)

    snap, sock = configure_the_collector
    code, out, = yaks("doctor")
    assert_equal 1, code
    assert_match(/^FAIL  agent collector\s+snapshot #{Regexp.escape(snap)} unreadable \(Errno::ENOENT\)/, out)
    assert_match(/unreadable \(Errno::ENOENT\) · busyyaks-collector.service active\s/, out)

    now = 1_800_000_000
    File.write(snap, JSON.generate("generated_at" => now - 2, "interval_s" => 5, "sessions" => [{}, {}]))
    Busyyaks::Clock.stub(:now, Time.at(now)) do
      _, out, = yaks("doctor")
      assert_match(/^FAIL  agent collector\s+no socket at #{Regexp.escape(sock)}/, out)
      server = UNIXServer.new(sock)
      assert_a_silent_socket_fails(server, sock)
      # it answers the ping (any collector's JSON object counts)
      answers = answer_every_ping(server)
      assert_an_answering_collector_is_ok
      answers.kill
      server.close
    end
    Busyyaks::Clock.stub(:now, Time.at(now + 16)) do
      _, out, = yaks("doctor")
      assert_match(/^FAIL  agent collector\s+snapshot 18s old \(stale\)/, out)
    end
  end

  def test_doctor_fails_a_config_whose_agents_is_no_mapping
    @runner = FakeRunner.new(answers: { %w[docker compose version] => ["2.32.4\n", true] })
    File.write(File.join(@home, "config/busyyaks.yml"), "roots: []\n")
    _, out, = yaks("doctor")
    assert_match(/^FAIL  agent collector\s+agents.collector: agents must be a mapping/, out)
  end

  def configure_the_collector
    snap = File.join(@home, "c/sessions.json")
    sock = File.join(@home, "c/read.sock")
    FileUtils.mkdir_p(File.dirname(snap))
    collector = { "snapshot" => snap, "read_socket" => sock, "tmux_timeout_seconds" => 1, "answer_timeout_seconds" => 5,
                  "transcripts" => [], }
    File.write(File.join(@home, "config/busyyaks.yml"), YAML.dump("agents" => { "collector" => collector }))
    [snap, sock]
  end

  def assert_a_silent_socket_fails(server, sock)
    # a socket that takes the connection and never answers: FAIL by name (card #479 review round 1), at the
    # answer deadline (the clock moved past it)
    silent = Thread.new { server.accept }
    calls = 0
    Busyyaks::Clock.stub(:monotonic, -> { (calls += 1) == 1 ? 0.0 : 100.0 }) do
      code, out, = yaks("doctor")
      assert_equal 1, code
      assert_match(/^FAIL  agent collector\s+#{Regexp.escape(sock)} does not answer \(no reply within 5s\)/, out)
    end
    Wait.join(silent, "the silent accept", seconds: 10).value.close
  end

  def answer_every_ping(server)
    Thread.new do
      loop do
        c = server.accept
        c.gets
        c.write("{\"ok\":true}\n")
        c.close
      end
    end
  end

  def assert_an_answering_collector_is_ok
    code, out, = yaks("doctor")
    assert_equal 0, code, out
    assert_match(/^ok    agent collector\s+snapshot 2s old · 2 sessions · busyyaks-collector.service active\s/, out)
    @runner = FakeRunner.new(answers: { %w[docker compose version] => ["2.32.4\n", true],
                                        %w[systemctl --user is-active] => ["inactive\n", false], })
    _, out, = yaks("doctor")
    assert_match(/^ok    agent collector\s+snapshot 2s old · 2 sessions · busyyaks-collector.service inactive\s/, out)
  end

  def test_the_real_runner_finds_programs_on_path_and_refuses_the_rest
    runner = CLI::Runner.new({ "PATH" => "/nonexistent:#{File.dirname(RbConfig.ruby)}" })
    assert_equal RbConfig.ruby, runner.which(File.basename(RbConfig.ruby))
    assert_nil runner.which("no-such-program-yaks")
    out, ok = runner.capture(File.basename(RbConfig.ruby), "-e", "print 42")
    assert_equal ["42", true], [out, ok]
    refute runner.capture(File.basename(RbConfig.ruby), "-e", "exit 3").last
    assert runner.system(File.basename(RbConfig.ruby), "-e", "exit 0")
    assert_raises(CLI::Refused) { runner.system("no-such-program-yaks") }
    assert_raises(CLI::Refused) { runner.exec("no-such-program-yaks") }
    assert_raises(CLI::Refused) { CLI::Runner.new({}) }
  end

  def test_http_down_names_the_address
    port = TCPServer.open("127.0.0.1", 0).then { |s| s.addr[1].tap { s.close } }
    e = assert_raises(CLI::Http::Down) { CLI::Http.get("127.0.0.1", port, "/up", {}) }
    assert_includes e.message, "127.0.0.1:#{port}:"
  end

  def test_http_answers_with_code_and_body
    server = TCPServer.open("127.0.0.1", 0)
    t = Thread.new do
      2.times do
        c = server.accept
        nil until c.gets == "\r\n"
        c.write "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok"
        c.close
      end
    end
    assert_equal [200, "ok"], CLI::Http.get("127.0.0.1", server.addr[1], "/up", {})
    assert_equal [200, "ok"], CLI::Http.post("127.0.0.1", server.addr[1], "/mcp", { "Content-Length" => "0" }, "")
  ensure
    Wait.join(t, "the fake server's thread", seconds: 5) if t
    server&.close
  end

  # the CI gate that runs the host-side tests uses MIN_RUBY's own version (scripts/ci/test.sh HOST_RUBY_IMAGE)
  def test_the_host_gate_runs_min_ruby
    # read as UTF-8 whatever the locale: a distro container has none (LANG unset → US-ASCII; scripts/ci/host-distros)
    script = File.read(File.expand_path("../../scripts/ci/test.sh", __dir__), encoding: "UTF-8")
    image = script[/^HOST_RUBY_IMAGE=ruby:(\S+)-slim/, 1]
    assert_equal CLI::MIN_RUBY, image.split(".").first(2).join(".")
  end

  # run's default os is uname's sysname: a non-Linux one is refused without passing os:
  def test_the_default_os_is_unames_sysname
    Etc.stub(:uname, { sysname: "Darwin", release: "24.0" }) do
      assert_equal "Darwin", CLI::Host.os
      out = StringIO.new
      err = StringIO.new
      code = CLI.run(%w[server status], home: @home, env: { "PATH" => "/usr/bin" }, out: out, err: err, runner: @runner)
      assert_equal [1, ""], [code, out.string]
      assert_includes err.string, "this is Darwin"
    end
  end
end
