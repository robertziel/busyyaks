# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require_relative "launcher_rules"

module Busyyaks
  # Where a session bin/launcher starts runs: config/busyyaks.yml `launch.sandbox` (required key). null = on the host,
  # as the operator's user (the pane runs the agent itself); {kind: coi, …} = each session in its own coi system
  # container (https://github.com/coipond/coi): root, systemd and Docker inside, the host's keys, tokens and env never
  # in it, egress and protected paths as the coi profile says. Stdlib only: bin/launcher, bin/sandbox-run and the
  # collector load it.
  #
  # How a coi session runs (coi's "Headless Orchestration" seam: coi builds the box, the orchestrator owns the tmux):
  #   1. bin/launcher stages <stage>/coi.toml (this session's coi config layer, COI_CONFIG) and <stage>/sandbox.json
  #      (the plan), and the pane runs `bin/sandbox-run <stage> -- <agent argv>`;
  #   2. bin/sandbox-run starts the HOLDER, `coi run --profile <p> --workspace <dir> --slot 1 -- sleep infinity`: coi's
  #      full sandbox (mounts, protected paths, credentials, network, monitoring) around a sleep, for the session's life;
  #   3. once the container runs, the board's MCP port is mapped into it (an Incus proxy device) and the agent runs in
  #      it from the pane: `coi container exec -t <ctr> … -- <agent argv>`;
  #   4. the agent exits, or the pane is killed → the holder is stopped and coi deletes the container. A container whose
  #      session is gone (a launcher that died mid-way) is killed by the launcher's sweep (`stale`).
  module Sandbox
    class Invalid < StandardError; end

    KEYS = %w[kind coi incus incus_project profile].freeze
    NAME = /\A[a-z0-9][a-z0-9_-]{0,62}\z/i

    # the names a boxed agent may be handed (the GitHub bots' files: GithubBots.credentials), each a path in its stage
    BOX_ENV = %w[GH_CONFIG_DIR GIT_CONFIG_GLOBAL].freeze

    module_function

    # → env (frozen) when every name is BOX_ENV's and every value a path inside `stage`, else Invalid
    def box_env!(env, stage)
      raise Invalid, "the box env must be a mapping" unless env.is_a?(Hash)

      env.each do |k, v|
        raise Invalid, "#{k} is not handed into the box (only #{BOX_ENV.join(', ')})" unless BOX_ENV.include?(k)
        unless v.is_a?(String) && v.start_with?("#{stage}/") && !v.split("/").include?("..") && !v.match?(/[\s[:cntrl:]]/)
          raise Invalid, "#{k} must be a path inside the session's stage"
        end
      end
      env.dup.freeze
    end

    # config/busyyaks.yml launch.sandbox → nil (the host) or a Coi
    def parse!(value)
      return nil if value.nil?
      unless value.is_a?(Hash)
        raise Invalid, "launch.sandbox must be null (sessions run on the host) or {kind: coi, coi, incus, " \
                       "incus_project, profile} (got #{value.inspect})"
      end

      extra = value.keys - KEYS
      raise Invalid, "launch.sandbox: unknown keys #{extra.join(', ')}" if extra.any?

      KEYS.each { |k| raise Invalid, "launch.sandbox.#{k} is required" unless value.key?(k) }
      raise Invalid, "launch.sandbox.kind must be coi (got #{value['kind'].inspect})" unless value["kind"] == "coi"

      Coi.new(coi: program!(value["coi"], "coi"), incus: program!(value["incus"], "incus"),
              project: name!(value["incus_project"], "incus_project"), profile: name!(value["profile"], "profile"))
    end

    def program!(value, name)
      LauncherRules.program!(value, setting: "launch.sandbox.#{name}", name: name)
    rescue LauncherRules::Invalid => e
      raise Invalid, e.message
    end

    def name!(value, key)
      return value if value.is_a?(String) && value.match?(NAME)

      raise Invalid, "launch.sandbox.#{key} must be a name (letters, digits, _ and -; got #{value.inspect})"
    end

    # A coi sandbox: the commands that build, enter, map and remove one session's container.
    class Coi
      CONFIG = "coi.toml"
      PLAN = "sandbox.json"
      # the launcher's own coi config layer (in its state dir), for the sweep: the Incus project its boxes are in
      SWEEP = "coi-sweep.toml"
      # every busyyaks container's name starts with it (COI_CONTAINER_PREFIX): the sweep touches no other
      PREFIX = "by-"
      # one container per session, always slot 1 (coi's slots are per session_name)
      SLOT = 1
      # the container's `code` user (coi container.CodeUID): who the agent runs as
      CODE_UID = 1000
      DEVICE = "busyyaks-mcp"
      # the launcher kinds whose start checks hold in a box: claude_code's read only the agent's argv (the box's
      # processes are in the host's /proc, ProcTree reaches them). The others read the agent's environment or a record
      # it writes on the host — not yet carried into a box: refused, never started unchecked.
      KINDS = %w[claude_code].freeze

      attr_reader :coi, :incus, :project, :profile

      def initialize(coi:, incus:, project:, profile:)
        @coi = coi
        @incus = incus
        @project = project
        @profile = profile
        freeze
      end

      def to_h = { "kind" => "coi", "coi" => coi, "incus" => incus, "incus_project" => project, "profile" => profile }

      # nil = a launcher of this kind may start in a box, else why not. A via_shell launcher is a function of the host
      # user's shell profile: the box has its own shell, never the host's profile.
      def refusal(kind, via_shell:)
        unless KINDS.include?(kind)
          return "#{kind} sessions cannot run in the coi sandbox yet (launch.sandbox): only #{KINDS.join(', ')}"
        end
        return nil unless via_shell

        "a via_shell launcher runs a function of the host's shell profile, which the coi sandbox does not have " \
          "(launch.sandbox): name the program itself"
      end

      # coi's name for a named session's container (internal/session/naming.go): prefix + sha256("session-name:<name>")
      # first 8 hex + "-<slot>"
      def container(session) = "#{PREFIX}#{Digest::SHA256.hexdigest("session-name:#{session}")[0, 8]}-#{SLOT}"

      # what coi is run with: this session's config layer (trusted, loaded last) and busyyaks's container prefix
      def env(stage) = { "COI_CONFIG" => File.join(stage, CONFIG), "COI_CONTAINER_PREFIX" => PREFIX }

      # The session's coi config layer: its name (the container's), the Incus project the MCP device goes into, the
      # repo at its host path (the stage's paths and the transcripts' project dirs hold in and out of the box), the
      # stage read-only (the agent's --plugin-dir and --mcp-config), Claude Code's own credentials (coi's catalog).
      def config(session:, stage:)
        <<~TOML
          [container]
          session_name = #{self.class.toml_string(session)}

          #{incus_table.chomp}

          [paths]
          preserve_workspace_path = true

          [[mounts.default]]
          host = #{self.class.toml_string(stage)}
          container = #{self.class.toml_string(stage)}
          readonly = true

          [[credentials]]
          bundle = "claude"
        TOML
      end

      def incus_table = "[incus]\nproject = #{self.class.toml_string(project)}\n"

      # The sweep's coi config layer, <dir>/coi-sweep.toml (0600, rewritten at each sweep): `coi container list` and
      # `coi kill` look in the configured Incus project, never only in coi's default one → what coi is run with.
      def sweep!(dir)
        path = File.join(dir, SWEEP)
        tmp = "#{path}.#{Process.pid}.tmp"
        File.open(tmp, File::WRONLY | File::CREAT | File::TRUNC, 0o600) { |f| f.write(incus_table) }
        File.rename(tmp, path)
        { "COI_CONFIG" => path, "COI_CONTAINER_PREFIX" => PREFIX }
      end

      # a TOML basic string: JSON's escapes are TOML's (\" \\ \n \uXXXX)
      def self.toml_string(value) = JSON.generate(value.to_s)

      # <stage>/coi.toml + <stage>/sandbox.json, 0600, never over a file already there
      # env: what the agent is handed in the box (Sandbox.box_env!: paths into its stage, never a secret)
      def stage!(stage, session:, dir:, mcp:, env: {})
        plan = { "sandbox" => to_h, "session" => session, "dir" => dir, "stage" => stage,
                 "mcp" => { "host" => mcp.fetch(:host), "port" => Integer(mcp.fetch(:port)) },
                 "env" => Sandbox.box_env!(env, stage), }
        { CONFIG => config(session: session, stage: stage), PLAN => JSON.generate(plan) }.each do |name, body|
          File.open(File.join(stage, name), File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.write(body) }
        end
      end

      # the pane's argv: sandbox-run (program = how this install runs a host program, Home.command) on the stage
      def wrap(argv, program:, stage:) = [*program, stage, "--", *argv]

      def holder(dir) = [coi, "run", "--profile", profile, "--workspace", dir, "--slot", SLOT.to_s, "--", "sleep", "infinity"]

      def running(session) = [coi, "container", "running", container(session)]

      def device(session, mcp)
        addr = "tcp:#{mcp.fetch(:host)}:#{mcp.fetch(:port)}"
        [incus, "--project", project, "config", "device", "add", container(session), DEVICE, "proxy", "listen=#{addr}",
         "connect=#{addr}", "bind=container",]
      end

      # env (Sandbox.box_env!: paths only) reaches the agent through `env` in the box — no coi flag, nothing secret
      def enter(session, dir, argv, env = {})
        pairs = env.empty? ? [] : ["env", *env.sort.map { |k, v| "#{k}=#{v}" }]
        [coi, "container", "exec", "-t", container(session), "--user", CODE_UID.to_s, "--group", CODE_UID.to_s, "--cwd",
         dir, "--", *pairs, *argv,]
      end

      def list = [coi, "container", "list", "--format", "json"]

      # the busyyaks containers (PREFIX) in `coi container list --format json` whose session is not in `live`
      def stale(list_json, live)
        rows = begin
          JSON.parse(list_json)
        rescue JSON::ParserError => e
          raise Invalid, "coi container list: not JSON (#{e.class})"
        end
        raise Invalid, "coi container list: not a list of containers" unless rows.is_a?(Array) && rows.all?(Hash)

        keep = live.map { |s| container(s) }
        rows.map { |r| r["name"].to_s }.select { |n| n.start_with?(PREFIX) && !keep.include?(n) }
      end

      def kill(name) = [coi, "kill", "--force", name]
    end

    # A process that is an `incus [--project P] exec <container> …` (what coi runs for `coi run` and `coi container
    # exec`) and the processes in that container: ProcTree follows a pane into its box through these.
    module IncusExec
      # the cgroup dirs Incus / LXC put a container's processes under (coi internal/monitor/cgroup.go): the dot form
      # first (Incus on cgroup2), then the legacy layouts
      PAYLOAD = %w[lxc.payload incus.payload lxc incus].freeze
      # the process name (/proc/<pid>/stat comm) whose argv ProcTree reads: no other process's argv is opened
      COMM = "incus"

      module_function

      # argv → the container's LXC name (<project>_<name> outside the default project), or nil: not an incus exec
      def target(argv)
        return nil unless File.basename(argv.first.to_s) == "incus"

        i = argv.index("exec")
        return nil unless i && argv[i + 1] && !argv[i + 1].start_with?("-")

        j = argv[0...i].index("--project")
        project = j ? argv[j + 1] : "default"
        project == "default" ? argv[i + 1] : "#{project}_#{argv[i + 1]}"
      end

      # argv of an `incus exec` → the dir it starts its command in (its --cwd, before the command's `--`), or nil. coi
      # passes the session's --cwd through (measured, coi v0.18.0): the box's processes' own cwd links are not
      # readable from the host (another user namespace), so this is where a boxed agent works.
      def cwd(argv)
        return nil unless target(argv)

        opts = argv[argv.index("exec")...(argv.index("--") || argv.size)]
        i = opts.index("--cwd")
        dir = i && opts[i + 1]
        # an argv string, not a kernel link: only a clean absolute path is a dir (`/a/../b` is unknown, never `/b`)
        dir if dir&.start_with?("/") && File.expand_path(dir) == dir
      end

      # a process's cgroup text → whether it is in any container (an LXC payload cgroup)
      def boxed?(cgroup)
        cgroup.to_s.each_line.any? do |line|
          segs = line.chomp.split(":", 3).last.to_s.split("/")
          segs.any? { |s| s.start_with?("lxc.payload.") || PAYLOAD.include?(s) }
        end
      end

      # a process that only carries the agent's argv into a box — `incus exec` or `coi container exec` — never the
      # agent itself: a start check that matched it would pass with no agent running in the box
      def wrapper?(argv)
        return true if target(argv)

        argv[1, 2] == %w[container exec]
      end

      # a process's /proc/<pid>/cgroup text → whether it is in the container `lxc_name`
      def member?(cgroup, lxc_name)
        cgroup.to_s.each_line.any? do |line|
          segs = line.chomp.split(":", 3).last.to_s.split("/")
          segs.include?("lxc.payload.#{lxc_name}") || segs.each_cons(2).any? { |a, b| PAYLOAD.include?(a) && b == lxc_name }
        end
      end
    end

    # <stage>/sandbox.json read back by bin/sandbox-run: the sandbox, the session, its dir and stage, the MCP endpoint
    Plan = Struct.new(:sandbox, :session, :dir, :stage, :mcp, :env, keyword_init: true) do
      def self.read!(stage)
        doc = JSON.parse(File.read(File.join(stage, Coi::PLAN)))
        ok = doc.is_a?(Hash) && doc.keys.sort == %w[dir env mcp sandbox session stage] &&
             %w[dir session stage].all? { doc[_1].is_a?(String) } && doc["mcp"].is_a?(Hash)
        raise Invalid, "#{stage}/#{Coi::PLAN} is not a sandbox plan" unless ok

        new(sandbox: Sandbox.parse!(doc["sandbox"]), session: doc["session"], dir: doc["dir"], stage: doc["stage"],
            mcp: { host: doc["mcp"]["host"].to_s, port: Integer(doc["mcp"]["port"]) },
            env: Sandbox.box_env!(doc["env"], doc["stage"]))
      rescue JSON::ParserError, SystemCallError, ArgumentError, TypeError => e
        raise Invalid, "#{stage}/#{Coi::PLAN}: #{e.class}"
      end
    end
  end
end
