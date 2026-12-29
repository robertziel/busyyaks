# frozen_string_literal: true

require_relative "wait"
require_relative "launcher_env"
require_relative "../../lib/busyyaks/clock"
require "tmpdir"
require "fileutils"
require "open3"
require "socket"
require "json"
require "etc"
require "yaml"
require "shellwords"
require_relative "host_program"

# bin/launcher itself, run as a process in a sandbox checkout (its own .env and config, a stub tmux that only records
# its calls, a git wrapper that fakes `clone`). What the launcher tests on this sandbox include; stdlib only.
module LauncherCase
  # the agent settings revision a launch carries: the suite's, test/fixtures/agents.yml
  AGENTS = YAML.safe_load_file(File.expand_path("../fixtures/agents.yml", __dir__))
  # a lead's start carries its key: bin/launcher keeps it in its state dir, never in the session
  LEAD_KEY = "ab" * 32
  MCP_TOKEN = "cd" * 32
  BOARD_TOKEN = "ef" * 32
  # the host allowlist (launch.commands): the fixture's by_two launchers + a hermes one
  INVOCATIONS = [*YAML.safe_load_file(File.expand_path("../fixtures/busyyaks.yml", __dir__)).dig("launch", "commands"),
                 { "kind" => "hermes", "command" => "hermes", "args" => ["chat"], "via_shell" => false },].freeze
  ROOT = File.expand_path("../..", __dir__)
  BOOT_SECONDS = 60 # the launcher's start, until its socket exists
  # launch.start_seconds of the sandbox: far above the 13 s a slow wrapper below takes, so a refusal "at
  # once" is told from one on the clock by its reason and its distance from this, never by the machine's speed
  START_SECONDS = 120
  COPY = %w[docker-compose.yml bin/launcher lib/busyyaks vendor/agents_kanban/ruby/lib config/engines.yml
            config/harnesses.yml skills config/agent_presets.yml deploy/coi].freeze

  def setup
    make_dirs
    copy_checkout
    write_env
    make_agents
    write_hermes_home
    stub("tmux", tmux_new_session + tmux_queries + tmux_screen)
    stub_git
    start
  end

  def make_dirs
    # under the user's home: the run dir's parents must not be writable by another user (LauncherRules.run_dir!)
    @base = File.realpath(Dir.mktmpdir("launcher-trust", Etc.getpwuid(Process.uid).dir))
    @co = File.join(@base, "checkout")
    @projects = File.join(@base, "projects")
    @bin = File.join(@base, "bin")
    @tmux_log = File.join(@base, "tmux.log")
    @clone_env = File.join(@base, "clone.env")
    FileUtils.mkdir_p([@projects, @bin, File.join(@co, "config"), File.join(@base, "sessions")])
  end

  def copy_checkout
    COPY.each do |f|
      FileUtils.mkdir_p(File.dirname(File.join(@co, f)))
      FileUtils.cp_r(File.join(ROOT, f), File.join(@co, f))
    end
    FileUtils.cp(File.join(ROOT, "test/fixtures/kanban.yml"), File.join(@co, "config/kanban.yml"))
    write_config(START_SECONDS)
  end

  def write_env
    LauncherEnv.write(@co, base: @base, projects: @projects, MCP_HOST: "127.0.0.1", MCP_HOST_PORT: "8081",
                           MCP_TOKEN: MCP_TOKEN, MCP_BOARD_TOKEN: BOARD_TOKEN)
  end

  def make_agents
    @entered = File.join(@base, "entered")
    @refuse = File.join(@base, "refuse")
    @pids = File.join(@base, "pids")
    @pane = File.join(@base, "pane.sh") # a pane command of a test's own: `sh pane.sh <session>`
    @dialog = File.join(@base, "dialog") # the pane shows a permission dialog
    # the pane draws Claude Code's trust prompt as it does today: unnumbered, the cursor on the choice the
    # trust_cursor file names (no = "No, exit", the default; yes), moved by send-keys Up / Down
    @trust_ui = File.join(@base, "trust_ui")
    FileUtils.cp(Open3.capture2("sh", "-c", "command -v bash").first.strip, File.join(@bin, "claude"))
    write_hermes
    @hermes = File.join(@base, "hermes_mode")
    # a process named hermes that is NOT the allowlisted program: it records any run other than the pane's own
    @pane_hermes = File.join(@base, "pane-bin/hermes")
    @pane_hermes_ran = File.join(@base, "pane-hermes-ran")
    @noplugin = File.join(@base, "noplugin") # a launcher command that drops the extra flags
    @nomcp = File.join(@base, "nomcp") # a launcher command that drops --mcp-config: no board MCP
  end

  def write_hermes
    # a hermes launch: its pane runs `hermes`. Like hermes v0.21.5: `skills list` shows the
    # skills of skills.external_dirs, `${BUSYYAKS_SKILLS_DIR}/busyyaks-skills` resolved from ITS environment
    File.write(File.join(@bin, "hermes"), <<~SH)
      #!/bin/sh
      if [ "$1" = skills ]; then
        grep -qF '${BUSYYAKS_SKILLS_DIR}/busyyaks-skills' "$HERMES_HOME/config.yaml" && [ -n "$BUSYYAKS_SKILLS_DIR" ] &&
          for d in "$BUSYYAKS_SKILLS_DIR"/busyyaks-skills/*; do echo "│ $(basename "$d") │ external │ local │ enabled │"; done
        exit 0
      fi
      # `hermes config`: what its overlay (HERMES_MANAGED_DIR) sets, read as the real one resolves it
      if [ "$1" = config ]; then
        [ "$2" = path ] && { echo "$HERMES_HOME/config.yaml"; exit 0; }
        [ -n "$HERMES_MANAGED_DIR" ] || { echo unset; exit 0; }
        case "$3" in
          display.busy_input_mode) echo queue ;; display.language) echo en ;; display.skin) echo default ;;
          tools.tool_search.enabled) echo false ;; mcp_servers.busyyaks.enabled) echo true ;;
          paste_collapse_char_threshold) echo 1 ;;
          mcp_servers.busyyaks.url) sed -n 's/^ *url: *//p' "$HERMES_MANAGED_DIR/config.yaml" ;;
        esac
        exit 0
      fi
      sleep 300
    SH
    File.chmod(0o755, File.join(@bin, "hermes"))
  end

  def write_hermes_home
    # hermes reads its skills from config.yaml skills.external_dirs: the inert line busyyaks's launch env fills
    @home = File.join(@base, "home") # the launcher's HOME: a launch writes nothing user-wide into it
    FileUtils.mkdir_p(@home)
    @hermes_home = File.join(@base, "hermes-home")
    FileUtils.mkdir_p(@hermes_home)
    File.write(File.join(@hermes_home, "config.yaml"),
               YAML.dump("skills" => { "external_dirs" => ["${BUSYYAKS_SKILLS_DIR}/busyyaks-skills"] },
                         "mcp_servers" => { "busyyaks" => { "enabled" => false } }))
  end

  # tmux: records every call; the pane shows Claude Code's trust prompt until Enter is pressed on it. new-session
  # starts the pane's process: a `claude --remote-control <session>` (a copy of bash named claude, so /proc shows
  # that argv), or — with the `refuse` file present — a bare shell, as when claude refused to start
  def tmux_new_session
    <<~SH
      echo "$*" >> #{@tmux_log}
      case "$1" in
        new-session)
          # the command the launcher typed (the last word) and its per-session env (-e K=V): the stub agent gets the
          # same --plugin-dir / BUSYYAKS_SKILLS_DIR the real one would (the launcher reads them off /proc)
          for a; do cmd=$a; done
          pd=$(printf '%s' "$cmd" | sed -nE 's/.*--plugin-dir ([^ ]+).*/\\1/p')
          mc=$(printf '%s' "$cmd" | sed -nE 's/.*--mcp-config ([^ ]+).*/\\1/p')
          printf '%s\n' "$cmd" > #{@base}/command
          for a; do case "$a" in BUSYYAKS_SKILLS_DIR=*|HERMES_MANAGED_DIR=*|HERMES_LANGUAGE=*) export "$a" ;; esac; done
          while [ "$1" != -s ]; do shift; done
          # each pane its own process group (setsid): teardown ends the whole group, its `sleep`s too — a TERM to the
          # pane's shell alone left them running 300 s (the flake gate's repeats ran out of tasks)
          if [ -e #{@pane} ]; then setsid sh #{@pane} "$2" "$pd" "$mc" >/dev/null 2>&1 &
          elif [ -e #{@refuse} ]; then setsid sleep 300 >/dev/null 2>&1 &
          elif [ -e #{@pane_hermes} ]; then setsid #{@pane_hermes} chat >/dev/null 2>&1 &
          elif [ -e #{@hermes} ]; then setsid #{@bin}/hermes chat >/dev/null 2>&1 &
          elif [ -e #{@noplugin} ]; then setsid #{@bin}/claude -c 'sleep 300; :' --mcp-config "$mc" --remote-control "$2" >/dev/null 2>&1 &
          elif [ -e #{@nomcp} ]; then setsid #{@bin}/claude -c 'sleep 300; :' --plugin-dir "$pd" --remote-control "$2" >/dev/null 2>&1 &
          else setsid #{@bin}/claude -c 'sleep 300; :' --mcp-config "$mc" --plugin-dir "$pd" --remote-control "$2" >/dev/null 2>&1 & fi
          echo $! >> #{@pids}; echo $! > #{@base}/pane.pid; echo "$2" > #{@base}/pane.name; date +%s.%N > #{@base}/started_at; exit 0 ;;
    SH
  end

  # what the launcher asks tmux: panes, sessions, names
  def tmux_queries
    <<~SH
      # `list-panes -a -F <name>\t<pid>` (the launch's record of its pane, launched?): the one pane's session + pid
      # panes_err: list-panes fails with it; no pane yet: `-a` answers nothing, as a server with none to list
      list-panes) [ -e #{@base}/panes_err ] && cat #{@base}/panes_err >&2 && exit 1
        [ -e #{@base}/pane.pid ] || { [ "$2" = -a ]; exit; }
        if [ "$2" = -a ]; then printf '%s\t%s\n' "$(cat #{@base}/pane.name)" "$(cat #{@base}/pane.pid)"; else cat #{@base}/pane.pid; fi
        exit 0 ;;
      kill-session) [ -e #{@base}/nokill ] && echo "server busy" >&2 && exit 1; exit 0 ;;
      has-session) grep -qx -- "$3" #{@base}/alive 2>/dev/null && exit 0
        [ -e #{@base}/nokill ] && [ -e #{@base}/pane.pid ] && exit 0; exit 1 ;;
      # `ls`: the names in the ls file; the sessions op's tab-separated format gets each name a path outside the root
      ls) if [ -e #{@base}/ls ]; then
            case "$*" in *"$(printf '\\t')"*) sed 's|$|\\t/elsewhere\\t1\\t0|' #{@base}/ls ;; *) cat #{@base}/ls ;; esac
            exit 0
          fi
          [ -e #{@base}/ls_err ] && cat #{@base}/ls_err >&2; exit 1 ;;
      display-message) exit 1 ;;
    SH
  end

  # the pane's screen and the keys pressed on it
  def tmux_screen
    <<~SH
      capture-pane)
        if [ -e #{@base}/quoting ]; then
          printf '%s\\n' "Run: echo 'Yes, I trust this folder'?" "❯ 1. Yes" "  2. No" "Enter to confirm · Esc to cancel"
        elif [ -e #{@dialog} ]; then printf '%s\\n' "Do you want to proceed?" "❯ 1. Yes" "Enter to confirm · Esc to cancel"
        elif [ -e #{@refuse} ]; then echo "Temp directory /tmp/claude-1000 is owned by uid 0, expected 1000."; echo '$ '
        elif [ -e #{@entered} ]; then echo "> "
        elif [ -e #{@trust_ui} ]; then
          if [ "$(cat #{@base}/trust_cursor 2>/dev/null)" = yes ]; then n='  '; y='❯ '; else n='❯ '; y='  '; fi
          printf '%s\n' " Accessing workspace:" "" " /projects/planted" "" " Quick safety check: Is this a project you created or one you trust?" "" \
            " ${n}No, exit" " ${y}Yes, I trust this folder" "" " Enter to confirm · Esc to cancel"
        else
          printf '%s\\n' "Do you trust the files in this folder?" "❯ 1. Yes, I trust this folder" "  2. No, exit"
        fi
        exit 0 ;;
      send-keys) case " $* " in *" Enter "*) [ -e #{@base}/deaf ] || touch #{@entered} ;; *" Down "*) echo yes > #{@base}/trust_cursor ;;
          *" Up "*) echo no > #{@base}/trust_cursor ;; esac; exit 0 ;;
    esac
    exit 0
    SH
  end

  def stub_git
    real_git = Open3.capture2("sh", "-c", "command -v git").first.strip
    stub("git", <<~SH)
      case " $* " in
        *" clone "*)
          env > #{@clone_env}; for a; do d=$a; done
          mkdir -p "$d/.git/objects/ab" "$d/.git/refs/heads"
          echo blob > "$d/.git/objects/ab/cdef"; echo 0123 > "$d/.git/refs/heads/main"; echo clone > "$d/CLONED"
          exit 0 ;;
      esac
      exec #{real_git} "$@"
    SH
  end

  def teardown
    File.readlines(@pids).each { |p| Process.kill("TERM", -p.to_i) rescue nil } if File.exist?(@pids) # each pane's group
    Process.kill("TERM", @pid) if @pid
    Process.wait(@pid) if @pid
    FileUtils.rm_rf(@base)
  end

  # scopes: nil = no systemd user manager in the sandbox (card 463); a test of the scope sweep gives its own.
  # sandbox: nil = sessions on the host; a test of the coi sandbox gives its own · github_bots: nil = off
  def write_config(start_seconds, scopes: nil, sandbox: nil, github_bots: nil, trusted: [])
    launch = { "trusted_paths" => trusted, "commands" => INVOCATIONS, "start_seconds" => start_seconds,
               "tmux" => "tmux", }.compact
    launch["scopes"] = scopes
    launch["sandbox"] = sandbox
    File.write(File.join(@co, "config/busyyaks.yml"), YAML.dump(
      "roots" => [{ "path" => "/projects", "prefix" => "" }], "search_depth" => 2,
      "owner_remotes" => ["github.com/you/"], "author_emails" => ["you@example.com"], "window_days" => 7,
      "reap_protect" => [], "auth" => { "provider" => "none" }, "agents" => { "collector" => "none" },
      "terminal" => { "public_host" => "deny", "max_open" => 4 }, "github_hook" => "none", "github_bots" => github_bots,
      "ci" => { "max_pending_minutes" => 60 },
      "skills" => { "max_bytes" => 65_536, "max_start_bytes" => 32_768, "project" => "allow", "local_dir" => nil },
      "launch" => launch
    ))
  end

  def restart(start_seconds, scopes: nil, sandbox: nil, github_bots: nil, trusted: [])
    stop
    write_config(start_seconds, scopes: scopes, sandbox: sandbox, github_bots: github_bots, trusted: trusted)
    start
  end

  def stop
    Process.kill("TERM", @pid)
    Process.wait(@pid)
    @pid = nil
  end

  # a launcher the config refuses: started, it exits → its log
  def refused_start
    log = File.join(@base, "refused.log")
    pid = Process.spawn(*HostProgram.command({ "PATH" => "#{@bin}:#{ENV.fetch('PATH')}", "HOME" => @home }, @co, "launcher",
                                             base: @base), %i[out err] => [log, "w"])
    Wait.for(-> { "the launcher to refuse its config: #{File.read(log)}" }, seconds: BOOT_SECONDS, every: 0.1) do
      Process.waitpid(pid, Process::WNOHANG)
    end
    File.read(log)
  end

  def stub(name, body)
    File.write(File.join(@bin, name), "#!/bin/sh\n#{body}")
    File.chmod(0o755, File.join(@bin, name))
  end

  def start
    @log = File.join(@base, "launcher.log")
    env = { "PATH" => "#{@bin}:#{ENV.fetch('PATH')}", "HERMES_HOME" => @hermes_home, "HOME" => @home,
            "GIT_SSH_COMMAND" => "false", "GIT_TEMPLATE_DIR" => "/nowhere",
            "GIT_CONFIG_COUNT" => "1", "GIT_CONFIG_KEY_0" => "protocol.file.allow", "GIT_CONFIG_VALUE_0" => "always", }
    @pid = Process.spawn(*HostProgram.command(env, @co, "launcher", base: @base), %i[out err] => [@log, "w"])
    sock = File.join(@base, "run/launcher.sock")
    # its boot (ruby + the engine) took > 10 s on the CI host under load (66 test workers, load 60 on 20 CPUs): wait
    # for the socket to accept a connection, or the process's exit, up to BOOT_SECONDS. The file alone is not enough:
    # UNIXServer.new binds (the file appears) before it listens, and a connect in between is refused
    Wait.for(-> { "the launcher's socket: #{File.read(@log)}" }, seconds: BOOT_SECONDS, every: 0.1) do
      flunk "the launcher exited: #{File.read(@log)}" if Process.waitpid(@pid, Process::WNOHANG)
      accepting?(sock)
    end
  end

  def accepting?(sock)
    File.socket?(sock) && UNIXSocket.open(sock) { true }
  rescue Errno::ECONNREFUSED
    false
  end

  # no project overrides: a launch carries the project's model overrides; a test that sends its own (or
  # none at all, to see the refusal: "models" => nil) names the key
  NO_OVERRIDES = { "id" => nil, "doc" => { "types" => {}, "subagents" => {} } }.freeze

  def ask(req)
    req = { "models" => NO_OVERRIDES }.merge(req) if req["op"] == "launch"
    UNIXSocket.open(File.join(@base, "run/launcher.sock")) do |s|
      s.puts(JSON.generate(req))
      JSON.parse(s.gets)
    end
  end

  def created
    f = File.join(@base, "state/created.json")
    File.exist?(f) ? JSON.parse(File.read(f)) : []
  end

  def launch(name)
    ask("op" => "launch", "path" => "/projects/#{name}", "session" => "by_#{name}_s", "type" => "lead",
        "launcher" => "fullclaude", "lead_key" => LEAD_KEY, "settings" => { "id" => 1, "doc" => AGENTS },
        "vars" => { "slug" => name, "session" => "by_#{name}_s", "agent" => "a", "type" => "lead", "cards" => "-" })
  end

  def tmux_calls = File.exist?(@tmux_log) ? File.read(@tmux_log) : ""

  def rule_file(repo, type) = File.join(@projects, repo, ".busyyaks/skills/agents/#{type}.md")

  # the file the Settings tab's Save writes (through the writer service)
  def agent_rule(repo, type, text)
    FileUtils.mkdir_p(File.dirname(rule_file(repo, type)))
    File.write(rule_file(repo, type), text)
  end

  # every file of the sandbox (the repos, the launcher's HOME, hermes's home, its state + run dirs, its log, what tmux
  # was asked to type) that holds `text`
  def holding(text)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: @base).map { File.join(@base, _1) }.select do |path|
      File.file?(path) && !File.symlink?(path) && File.binread(path).include?(text)
    end.sort
  end

  # The suite's agent settings with a hermes launcher (its harness runs HERMES_MODEL) that `types` run, and
  # every subagent's model on it
  HERMES_MODEL = "hm-1"
  def hermes_doc(types)
    hermes = { "key" => "hermes", "label" => "hermes", "kind" => "hermes", "command" => "hermes", "args" => ["chat"],
               "via_shell" => false, "models" => [HERMES_MODEL], }
    ts = AGENTS["agent_types"].map do |t|
      next t unless types.include?(t["key"])

      t.merge("launchers" => t["launchers"] + ["hermes"], "model" => t["model"].merge("hermes" => HERMES_MODEL))
    end
    subs = AGENTS["subagents"].map { |s| s.merge("model" => s["model"].merge("hermes" => HERMES_MODEL)) }
    AGENTS.merge("launchers" => AGENTS["launchers"] + [hermes], "agent_types" => ts, "subagents" => subs)
  end

  # A lead of project "fresh" (made by the launcher: trusted) started on a hermes launcher → the launcher's answer.
  # The block runs after the repo exists, before the launch (to put files into it).
  def launch_hermes
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    yield if block_given?
    FileUtils.touch(@hermes)
    # the lead on hermes (a prompted type; a standalone one has no prompt): every type under it runs hermes too
    doc = hermes_doc(AGENTS["agent_types"].map { _1["key"] })
    doc = doc.merge("agent_types" => doc["agent_types"].map {
 _1["key"] == "lead" ? _1.merge("prompt" => "work on {slug}") : _1 })
    ask("op" => "launch", "path" => "/projects/fresh", "session" => "by_fresh_s", "type" => "lead", "launcher" => "hermes",
        "lead_key" => LEAD_KEY, "settings" => { "id" => 3, "doc" => doc },
        "vars" => { "slug" => "fresh", "session" => "by_fresh_s", "agent" => "a", "type" => "lead", "cards" => "-" })
  end

  # the start check waits on the REAL signal, not a fixed window — a planted repo (trust left: no trust wait)
  def planted(name)
    Open3.capture3("git", "init", "-q", File.join(@projects, name))
  end
end
