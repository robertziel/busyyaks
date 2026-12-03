# frozen_string_literal: true

require "fileutils"
require "json"
require "shellwords"
require_relative "board_mcp"

module Busyyaks
  # What makes a Codex session a board agent (card 747), per launch and never in the operator's own Codex home: an
  # overlay CODEX_HOME in the session's stage. Measured on Codex 0.166.0 / 0.169.1 (scripts/harness-lab):
  # - skills reach the model only from `<CODEX_HOME>/skills` (or the user-wide ~/.agents/skills, which busyyaks never
  #   writes); `-c skills.config` only switches known skills on or off. So the stage's skills go in the overlay's
  #   skills/, beside a link to each of the operator's own skills;
  # - everything else of the operator's Codex home is linked (auth, sessions, history: a session writes through the
  #   links, nothing is replaced), except config.toml — COPIED, since Codex writes into it on every run (a link would
  #   carry those writes, and nothing of busyyaks goes in it) — and its daemon state (app-server-control,
  #   app-server-daemon, .tmp, packages: a link there stops Codex from starting), which Codex creates in the overlay;
  # - the board's MCP comes in `-c mcp_servers.busyyaks.*` flags (the URL and the NAME of the env var holding the
  #   token): the launch shell reads the token from a 0600 file in the stage into that variable
  #   (`BUSYYAKS_MCP_TOKEN="$(cat <file>)" codex …`), so it is on no argv, in no log and in no file outside the stage;
  # - a repo busyyaks trusts: `-c projects={"<dir>"={trust_level="trusted"}}` (this run only: no prompt); any other
  #   keeps Codex's own folder prompt on screen for the operator.
  # Pure Ruby + stdlib: bin/launcher (host) requires this file alone.
  module CodexBoard
    class Invalid < StandardError; end

    DIR = "codex-home"
    SECRETS = "codex"
    TOKEN = "token"
    TOKEN_VAR = "BUSYYAKS_MCP_TOKEN"
    HOME_VAR = "CODEX_HOME"
    COPIED = "config.toml"
    SKILLS = "skills"
    # Codex's own daemon state: never linked (measured: a linked app-server-daemon stops the start)
    UNLINKED = %w[app-server-control app-server-daemon .tmp packages].freeze

    module_function

    def mcp!(env)
      BoardMcp.endpoint!(env)
    rescue BoardMcp::Invalid => e
      raise Invalid, e.message
    end

    def home(stage) = File.join(stage, DIR)
    def skills_dir(stage) = File.join(home(stage), SKILLS)
    def token_path(stage) = File.join(stage, SECRETS, TOKEN)
    def env(stage) = { HOME_VAR => home(stage) }

    # The operator's Codex home: CODEX_HOME of the launcher's environment, else ~/.codex. Required to exist (a Codex
    # never started here has no login to run with): refused, naming it.
    def user_home!(environ)
      dir = environ["CODEX_HOME"].to_s.empty? ? File.join(environ.fetch("HOME"), ".codex") : environ["CODEX_HOME"]
      raise Invalid, "the Codex home #{dir} does not exist: start codex once and log in" unless File.directory?(dir)

      dir
    end

    # Writes the overlay (0700) around the staged skills and the token (0600) → the env that hands it to Codex
    def stage!(stage, mcp, user_home:)
      FileUtils.mkdir_p(skills_dir(stage), mode: 0o700)
      File.chmod(0o700, home(stage))
      Dir.children(user_home).sort.each { |name| place(stage, user_home, name) }
      secrets = File.join(stage, SECRETS)
      FileUtils.mkdir_p(secrets, mode: 0o700)
      File.chmod(0o700, secrets)
      File.open(token_path(stage), File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.write(mcp.fetch(:token)) }
      env(stage)
    end

    def place(stage, user_home, name)
      src = File.join(user_home, name)
      dest = File.join(home(stage), name)
      return if UNLINKED.include?(name)
      return link_skills(stage, src) if name == SKILLS
      return File.open(dest, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.write(File.read(src)) } if name == COPIED

      File.symlink(src, dest)
    end

    # the operator's own skills, each linked beside the stage's (whose names carry a per-launch token: never theirs)
    def link_skills(stage, src)
      return unless File.directory?(src)

      Dir.children(src).sort.each do |n|
        dest = File.join(skills_dir(stage), n)
        File.symlink(File.join(src, n), dest) unless File.exist?(dest)
      end
    end

    # The -c flags of this launch: the board's MCP (its url, the env var holding the token, required before the first
    # turn, its tools without a prompt each) and, for a repo busyyaks trusts, the trust of that one directory for this run
    def flags(url:, dir:, trusted:)
      base = "mcp_servers.#{BoardMcp::NAME}"
      out = ["-c", "#{base}.url=#{JSON.generate(url)}", "-c", "#{base}.bearer_token_env_var=#{JSON.generate(TOKEN_VAR)}",
             # measured (lab): without `required` a slow MCP start lets the first turn go out with none of the board's
             # tools; without the approval mode every board call stops on "Allow the busyyaks MCP server to run tool …?"
             "-c", "#{base}.required=true", "-c", "#{base}.default_tools_approval_mode=\"approve\"",]
      out += ["-c", "projects={#{JSON.generate(dir)}={trust_level=\"trusted\"}}"] if trusted
      out
    end

    # The launch line's prefix: the token read from its file by the launch shell itself
    def shell_prefix(stage) = "#{TOKEN_VAR}=\"$(cat #{Shellwords.escape(token_path(stage))})\""

    # nil when the running codex has this launch's home, its token and the board's MCP flag, else why (its environment
    # and argv read as data; the token's value is only compared, never shown)
    def refusal(environ, argv, stage, url:)
      return "its codex runs without this launch's #{HOME_VAR} (#{home(stage)}): it has no skills" \
        unless environ[HOME_VAR] == home(stage)
      return "its codex runs without #{TOKEN_VAR}: the board's MCP cannot sign in" if environ[TOKEN_VAR].to_s.empty?

      want = "mcp_servers.#{BoardMcp::NAME}.url=#{JSON.generate(url)}"
      return nil if argv.each_cons(2).any? { |a, b| a == "-c" && b == want }

      "its codex runs without the board's MCP (-c #{want})"
    end
  end
end
