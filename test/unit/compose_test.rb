# frozen_string_literal: true

require "test_helper"
require "yaml"
require "open3"
require "tmpdir"
require "fileutils"

# The compose file is deployment wiring: the `test` service must build its OWN image. Building and tagging
# the live stack's image (busyyaks:local) from it would mean that running the suite on a branch
# re-tags the live image with untested code, and bin/web migrates on start: a live recreate would migrate the
# live DB with a branch's migration.
class ComposeTest < Minitest::Test
  COMPOSE = YAML.safe_load_file(File.expand_path("../../docker-compose.yml", __dir__), aliases: true)

  # `yaks` names the stack's services in one constant: exactly the compose services without a profile
  def test_the_cli_services_are_the_profile_less_compose_services
    require_relative "../../cli/yaks"
    live = COMPOSE.fetch("services").reject { |_, s| s.key?("profiles") }.keys
    assert_equal live.sort, Busyyaks::CLI::SERVICES.sort
  end

  # six services building one tag at once raced in containerd's unpack: `up --build` failed now and then (card #573)
  def test_only_web_builds_the_live_image_and_the_others_wait_for_it
    services = YAML.safe_load_file(File.expand_path("../../docker-compose.yml", __dir__), aliases: true).fetch("services")
    live = services.slice("web", "mcp", "scanner", "github", "notifier", "writer")
    assert_equal %w[web], live.select { |_, s| s.key?("build") }.keys
    live.each { |name, s| assert_equal "never", s["pull_policy"], "#{name}: no registry is asked for the local image" }
    live.except("web").each do |name, s|
      assert_equal "service_healthy", s.dig("depends_on", "web", "condition"), "#{name} starts after web built the image"
    end
  end

  def test_the_test_service_never_tags_the_live_image
    services = COMPOSE.fetch("services")
    test = services.fetch("test")
    live = services.values_at("web", "mcp", "scanner", "github", "notifier", "writer").compact.map { |s| s["image"] }.uniq
    assert_equal ["busyyaks:local"], live, "the live services share one image"
    assert_equal "busyyaks:test", test["image"]
    refute_includes live, test["image"], "the test service must not tag the live image"
    assert_includes test.fetch("profiles"), "test"
  end

  # The live services run as the host user (.env HOST_UID/HOST_GID), never root: ./data stays the operator's, and the
  # launcher's 0600 socket is reachable from the containers that mount it.
  def test_live_services_run_as_the_host_user
    services = COMPOSE.fetch("services").values_at("web", "mcp", "scanner", "github", "notifier", "writer")
    assert_equal ["${HOST_UID:?}:${HOST_GID:?}"], services.map { |s| s["user"] }.uniq
    example = File.read(File.expand_path("../../.env.example", __dir__))
    assert_match(/^HOST_UID=\d+$/, example)
    assert_match(/^HOST_GID=\d+$/, example)
  end

  # .env PROJECTS_MOUNT is the one place the container's projects path is set: the mount, the env every service reads
  # (Config.load checks the roots against it, the launcher maps it back to PROJECTS_ROOT) and git's trust are all it.
  # git trusts a repo owned by another uid only under it — never every directory (no system-wide safe.directory '*').
  def test_projects_mount_is_single_sourced_and_the_only_trusted_path
    app = COMPOSE.fetch("x-app")
    env = app.fetch("environment")
    assert_includes app.fetch("volumes"), "${PROJECTS_ROOT:?}:${PROJECTS_MOUNT:?}:ro"
    assert_equal "${PROJECTS_MOUNT:?}", env.fetch("PROJECTS_MOUNT")
    # the host side of the mount, for the host paths git writes into a linked worktree's files (card #268)
    assert_equal "${PROJECTS_ROOT:?}", env.fetch("PROJECTS_ROOT")
    git = { "GIT_CONFIG_COUNT" => "11", "GIT_CONFIG_KEY_0" => "safe.directory",
            "GIT_CONFIG_VALUE_0" => "${PROJECTS_MOUNT:?}/*", }
    assert_equal(git, env.slice("GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0"))
    refute_match(/git config .*safe\.directory/, File.read(File.expand_path("../../Dockerfile", __dir__)))
  end

  # card #280: every live service reads repos through a GitRead child, so every one mounts the operator's global git
  # excludes (.env GIT_EXCLUDES_FILE) read-only as the only file of GIT_EXCLUDES_DIR — never a dir Docker would create
  def test_every_live_service_mounts_the_global_git_excludes
    env = COMPOSE.dig("x-app", "environment")
    assert_equal "/etc/busyyaks/git", env.fetch("GIT_EXCLUDES_DIR")
    mount = { "type" => "bind", "source" => "${GIT_EXCLUDES_FILE:?}", "target" => "/etc/busyyaks/git/ignore",
              "read_only" => true, "bind" => { "create_host_path" => false }, }
    live = COMPOSE.fetch("services").reject { |_, s| s.key?("profiles") }
    live.each do |name, s|
      assert_includes Array(s["volumes"] || COMPOSE.dig("x-app", "volumes")), mount, name
    end
    assert_equal "/app/test/fixtures/git-excludes", COMPOSE.dig("services", "test", "environment", "GIT_EXCLUDES_DIR")
    assert_equal ["ignore"], Dir.children(File.expand_path("../fixtures/git-excludes", __dir__))
  end

  # card #429: the writer is the ONE service that mounts the projects read-write (it writes <repo>/.busyyaks/workflow.yml
  # and nothing else); every other one gets x-app's read-only mount. It asks no launcher.
  def test_only_the_writer_mounts_the_projects_read_write
    rw = "${PROJECTS_ROOT:?}:${PROJECTS_MOUNT:?}"
    live = COMPOSE.fetch("services").reject { |_, s| s.key?("profiles") }
    writers = live.select { |_, s| Array(s["volumes"] || COMPOSE.dig("x-app", "volumes")).include?(rw) }.keys
    assert_equal ["writer"], writers
    w = live.fetch("writer")
    assert_equal ["bin/writer"], w.fetch("command")
    refute w.fetch("environment").key?("LAUNCHER_SOCKET")
    refute_includes w.fetch("volumes"), "${PROJECTS_ROOT:?}:${PROJECTS_MOUNT:?}:ro"
    # Settings → Agent rules: which scanned repo is this checkout — its skills/ read-only, the writer's only extra mount
    assert_includes w.fetch("volumes"), "./skills:/busyyaks/skills:ro"
    assert_includes File.read(File.expand_path("../../bin/writer", __dir__)), 'own_skills: "/busyyaks/skills"'
    live.except("writer").each { |name, s| refute_includes Array(s["volumes"]), "./skills:/busyyaks/skills:ro", name }
    assert_equal "service_healthy", w.dig("depends_on", "web", "condition")   # web migrates first: workflow_files exists
    env = COMPOSE.dig("x-app", "environment")
    assert_equal "/data/run/writer.sock", env.fetch("WRITER_SOCKET")
    # the sync period is Settings → Runtime: no service gets it from the env
    refute env.key?("WRITER_SYNC_SECONDS")
  end

  # the MCP port's host address is .env MCP_HOST, the same value the host scripts call it on
  def test_mcp_host_is_single_sourced
    assert_equal ["${MCP_HOST:?}:${MCP_HOST_PORT:?}:${MCP_CONTAINER_PORT:?}"], COMPOSE.dig("services", "mcp", "ports")
    root = File.expand_path("../..", __dir__)
    %w[bin/daily-report deploy/install-daily-timer.sh].each do |f|
      src = File.read(File.join(root, f))
      refute_includes src, "127.0.0.1", f
      assert_match(/\$\{?MCP_HOST\b/, src, f)
    end
  end

  # the Hosts the web app answers (lib/busyyaks/host_guard.rb) come from .env, and the healthcheck asks with an allowed
  # one — the container port is not (card #253)
  def test_allowed_hosts_are_env_and_the_healthcheck_sends_one
    env = COMPOSE.dig("x-app", "environment")
    assert_equal ["${WEB_HOST_PORT:?}", "${PUBLIC_HOST?}"], env.values_at("WEB_HOST_PORT", "PUBLIC_HOST")
    check = COMPOSE.dig("services", "web", "healthcheck", "test").join(" ")
    assert_includes check, %("Host" => "127.0.0.1:\#{ENV.fetch('WEB_HOST_PORT')}")
  end

  # The launcher socket (whoever reaches it launches sessions and types into them) lives in its own host dir, .env
  # LAUNCHER_RUN_DIR, mounted only into the services that ask the launcher; never under ./data, which every service mounts.
  def test_launcher_socket_reaches_only_web_mcp_and_notifier
    services = COMPOSE.fetch("services")
    base = COMPOSE.dig("x-app", "volumes")
    mount = { "type" => "bind", "source" => "${LAUNCHER_RUN_DIR:?}", "target" => "/launcher",
              "bind" => { "create_host_path" => false }, }
    refute_includes base, mount
    %w[web mcp notifier].each do |name|
      s = services.fetch(name)
      # web also reaches the github service's socket (Settings → Git hosts); card #752: and ./custom
      own = name == "web" ? ["git-hosts-run:/git-hosts-run", CUSTOM] : []
      assert_equal base + [mount] + own, s.fetch("volumes"), name
      assert_equal "/launcher/launcher.sock", s.fetch("environment").fetch("LAUNCHER_SOCKET"), name
    end
    %w[scanner github].each do |name|
      s = services.fetch(name)
      # github also holds the git host's token volume (test_the_git_host_token_is_the_github_services_alone)
      own = name == "github" ? %w[git-hosts:/var/lib/busyyaks/git-hosts git-hosts-run:/git-hosts-run] : []
      assert_equal base + own, s.fetch("volumes"), "#{name} gets x-app's volumes only"
      refute s.fetch("environment").key?("LAUNCHER_SOCKET"), name
    end
    root = File.expand_path("../..", __dir__)
    src = File.read(File.join(root, "bin/launcher"))
    refute_includes src, "data/run", "the launcher keeps nothing under ./data"
    assert_includes src, 'SOCKET = File.join(RUN_DIR, "launcher.sock")'
    refute_includes File.read(File.join(root, "deploy/install-launcher.sh")), "data/run"
    assert_match(/^LAUNCHER_RUN_DIR=/, File.read(File.join(root, ".env.example")))
  end

  # card #752: ./custom (the deployment's own skins and CSS) is mounted read-only into web alone — the service that
  # renders pages — and never created by Docker (root-owned: the operator could not write into it); the two dirs the
  # app reads there are fixed in compose, like ATTACHMENTS_DIR, and bin/setup makes ./custom
  CUSTOM = { "type" => "bind", "source" => "./custom", "target" => "/custom", "read_only" => true,
             "bind" => { "create_host_path" => false }, }.freeze

  def test_custom_is_mounted_read_only_into_web_alone
    env = COMPOSE.dig("x-app", "environment")
    assert_equal %w[/custom/skins /custom/styles], env.values_at("SKINS_LOCAL_DIR", "CUSTOM_STYLES_DIR")
    holders = COMPOSE.fetch("services").select do |_, s|
      Array(s["volumes"]).any? { |v| (v.is_a?(Hash) ? v["source"] : v.to_s.split(":").first).to_s.start_with?("./custom") }
    end
    assert_equal ["web"], holders.keys
    assert_includes holders.fetch("web").fetch("volumes"), CUSTOM
    refute COMPOSE.dig("x-app", "volumes").any? { _1.to_s.include?("custom") }
    refute_includes COMPOSE.to_s, "/data/skins", "the deployment's skins moved out of ./data"
    root = File.expand_path("../..", __dir__)
    assert_match(%r{^/custom/$}, File.read(File.join(root, ".gitignore")))
    assert_match(/^custom$/, File.read(File.join(root, ".dockerignore")), "never in the image")
    assert_includes File.read(File.join(root, "bin/setup")), "mkdir -p custom"
    test_env = COMPOSE.dig("services", "test", "environment")
    %w[SKINS_LOCAL_DIR CUSTOM_STYLES_DIR].each { assert_match(%r{\A/tmp/busyyaks-test-}, test_env.fetch(_1), _1) }
  end

  # the daily report's bearer is its own, scoped token: the MCP service takes both, the host scripts send only that one
  def test_daily_report_uses_the_report_token
    env = COMPOSE.dig("services", "mcp", "environment")
    assert_equal ["${MCP_TOKEN:?}", "${MCP_REPORT_TOKEN:?}"], env.values_at("MCP_TOKEN", "MCP_REPORT_TOKEN")
    root = File.expand_path("../..", __dir__)
    %w[bin/daily-report deploy/install-daily-timer.sh].each do |f|
      src = File.read(File.join(root, f))
      assert_includes src, "MCP_REPORT_TOKEN", f
      refute src.match?(/\bMCP_TOKEN\b/), "#{f} names MCP_TOKEN"
      refute_match(/-H "Authorization: Bearer \$/, src, "#{f}: a bearer in curl's argv is readable in /proc")
    end
  end

  # every git in the containers never fetches on demand (defence in depth: busyyaks runs no git CLI on scanned repos)
  def test_container_git_never_lazy_fetches
    %w[web mcp scanner notifier github writer].each do |name|
      env = COMPOSE.dig("services", name, "environment")
      assert_equal "1", env["GIT_NO_LAZY_FETCH"], name
      n = Integer(env.fetch("GIT_CONFIG_COUNT"))
      pairs = (0...n).to_h { |i| [env.fetch("GIT_CONFIG_KEY_#{i}"), env.fetch("GIT_CONFIG_VALUE_#{i}")] }
      assert_equal "${PROJECTS_MOUNT:?}/*", pairs.delete("safe.directory"), name
      assert_equal "never", pairs.delete("protocol.allow"), name
      assert pairs.all? { |k, v| k.match?(/\Aprotocol\.[a-z0-9]+\.allow\z/) && v == "never" }, name
    end
  end

  # the git host's token is a file in the named volume git-hosts — mounted into the github service and no
  # other (not ./data, not the projects mount: every service has those); its socket (connect / test / disconnect) is in
  # git-hosts-run, mounted into web and github only; no service gets a GitHub env key
  def test_the_git_host_token_is_the_github_services_alone
    assert_equal %w[git-hosts git-hosts-run], COMPOSE.fetch("volumes").keys
    holders = lambda do |vol|
      COMPOSE.fetch("services").select { |_, svc| Array(svc["volumes"]).any? { _1.to_s.start_with?("#{vol}:") } }.keys
    end
    assert_equal ["github"], holders.call("git-hosts")
    assert_equal %w[web github], holders.call("git-hosts-run")
    assert_equal "/var/lib/busyyaks/git-hosts", COMPOSE.dig("services", "github", "environment", "GIT_HOSTS_DIR")
    COMPOSE.fetch("services").each do |name, svc|
      env = svc["environment"].is_a?(Hash) ? svc["environment"].keys : []
      assert_empty env & %w[GITHUB_LOGIN GITHUB_TOKEN], name
    end
    %w[web github].each do |name|
      assert_equal "/git-hosts-run/git-hosts.sock", COMPOSE.dig("services", name, "environment", "GIT_HOSTS_SOCKET"), name
    end
  end

  # bin/launcher refuses a LAUNCHER_STATE_DIR inside (or around) anything a container mounts; its `mounted:` list must
  # cover every host source compose binds — a new kind of source fails here until the launcher checks it too
  def test_the_launchers_mounted_list_covers_every_compose_bind
    # (a bare container path, e.g. the test service's "/app/public/app", is an anonymous volume: no host source)
    # (a named volume, declared at compose's top level, is Docker's: no host path to overlap)
    named = COMPOSE.fetch("volumes", {}).keys
    sources = COMPOSE.fetch("services").values.flat_map { |svc| Array(svc["volumes"]) }.filter_map do |v|
      v.is_a?(Hash) ? v.fetch("source") : v[/\A(\$\{[^}]+\}|[^:]+):/, 1]
    end.uniq - named
    kinds = sources.filter_map do |src|
      case src
      # one FILE, not a dir (card #280): a container sees that file and nothing beside it, so no state dir can be in
      # it, and one around it shows the container nothing else
      when "${GIT_EXCLUDES_FILE:?}" then nil
      when ".", %r{\A\./} then "the busyyaks checkout"
      when "${PROJECTS_ROOT:?}" then "PROJECTS_ROOT"
      when "${LAUNCHER_RUN_DIR:?}" then "the launcher socket dir"
      else flunk "compose binds #{src}, which bin/launcher's LAUNCHER_STATE_DIR check does not know"
      end
    end.uniq
    launcher = File.read(File.expand_path("../../bin/launcher", __dir__))
    mounted = launcher[/mounted: \{(.*?)\}/m, 1]
    refute_nil mounted
    { "PROJECTS_ROOT" => "PROJECTS_ROOT", "the busyyaks checkout" => "ROOT", "./data" => 'File.join(ROOT, "data")',
      "the launcher socket dir" => "RUN_DIR", }.each { |k, v| assert_includes mounted, %("#{k}" => #{v}) }
    kinds.each { |k| assert_includes mounted, %("#{k}" =>) }
  end

  # PostgreSQL 18+ keeps a cluster at /var/lib/postgresql/<major>/docker: with an old-layout cluster still mounted
  # there (PG_VERSION at its root) the image would initdb an empty cluster beside it and web would migrate a blank
  # database. The service's entrypoint refuses that, naming the upgrade steps; an empty mount starts postgres.
  def test_the_postgres_service_refuses_an_old_layout_cluster_and_starts_on_an_empty_one
    pg = COMPOSE.fetch("services").fetch("postgres")
    assert_includes pg.fetch("volumes"), "./data/postgres:/var/lib/postgresql"
    assert_equal %w[sh -c], pg.fetch("entrypoint").first(2)
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "bin")
      FileUtils.mkdir_p(bin)
      File.write(File.join(bin, "docker-entrypoint.sh"), "#!/bin/sh\necho \"started $*\"\n")
      File.chmod(0o755, File.join(bin, "docker-entrypoint.sh"))
      data = File.join(dir, "data")
      FileUtils.mkdir_p(data)
      # compose's $$ is a literal $ in the container; the data mount point is the test's dir
      script = pg.fetch("entrypoint")[2].gsub("$$", "$").gsub("/var/lib/postgresql", data)
      run = -> { Open3.capture3({ "PATH" => "#{bin}:#{ENV.fetch('PATH')}", "PG_MAJOR" => "19" }, "sh", "-c", script) }

      out, err, status = run.call
      assert status.success?, err
      assert_equal "started postgres -c listen_addresses=\n", out

      File.write(File.join(data, "PG_VERSION"), "16\n")
      out, err, status = run.call
      refute status.success?
      assert_empty out, "postgres never starts beside an old cluster"
      assert_match(/holds a PostgreSQL 16 cluster in the old layout/, err)
      assert_match(/this image is PostgreSQL 19/, err)
      assert_match(/docs\/DEPLOY\.md § Upgrading PostgreSQL/, err)
    end
  end
end
