#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "io/console"
require "json"
require "open3"
require "pty"
require_relative "../../lib/busyyaks/clock"

# Records the README's terminal GIFs (scripts/readme-images/gifs) on the disposable machine scripts/ci/machine-run boots
# (its `film` mode, as `ci`): README § Quickstart typed into a real login shell and run for real — `install` (clone,
# bin/setup, .env, bin/setup check) and `start` (compose up, the collector and launcher units, yaks server status). Each
# is an asciicast v2 in CI_ARTIFACTS. The machine is empty but for two made-up repos. Stood in for: the clone URL reads
# this checkout (git insteadOf), and $EDITOR is a script that fills the values a reader types and prints them. A
# command that fails fails the recording.
module ReadmeTerminal
  COLS = 96
  ROWS = 30
  STEP_SECONDS = 900
  # printed by the shell after each command: its exit status, in an escape sequence no terminal draws
  DONE = /\e\]777;done;(\d+)\a/

  # one recording: a bash on a PTY, typed into; every byte it prints is kept with its time
  class Cast
    def initialize(path, dir)
      @events = []
      @path = path
      @started = now
      env = { "PROMPT_COMMAND" => %q(printf '\e]777;done;%s\a' "$?"), "PS1" => '\[\e[1;32m\]\w\[\e[0m\] $ ',
              "TERM" => "xterm-256color", }
      @out, @in, @pid = PTY.spawn(env, "bash", "--norc", "--noprofile", chdir: dir)
      @out.winsize = [ROWS, COLS]
      wait
    end

    def run(command)
      command.each_char do |c|
        @in.write(c)
        drain(0.02)
      end
      drain(0.3)
      @in.write("\n")
      status = wait
      raise "#{command}: exit #{status}" unless status.zero?

      drain(0.6)
    end

    def finish
      @in.write("exit\n")
      head = { version: 2, width: COLS, height: ROWS, env: { TERM: "xterm-256color" } }
      lines = @events.map { |at, text| JSON.generate([at.round(3), "o", text]) }
      File.write(@path, [JSON.generate(head), *lines].join("\n") << "\n")
    ensure
      Process.wait(@pid)
    end

    private

    def now = Busyyaks::Clock.monotonic

    # prints until the shell's next prompt → the command's exit status
    def wait
      limit = now + STEP_SECONDS
      seen = +""
      while now < limit
        seen << drain(0.1)
        return seen[DONE, 1].to_i if seen.match?(DONE)
      end
      raise "no prompt within #{STEP_SECONDS} s; the last output: #{seen[-400..]}"
    end

    def drain(seconds)
      limit = now + seconds
      got = +""
      while (left = limit - now).positive?
        next unless @out.wait_readable(left)

        bytes = @out.readpartial(65_536)
        text = (@rest.to_s.b + bytes).force_encoding("UTF-8")
        @rest = text.valid_encoding? ? "" : text.byteslice(text.scrub("").bytesize..)
        text = text.scrub("")
        @events << [now - @started, text]
        got << text
      end
      got
    end
  end

  module_function

  def sh(*cmd)
    out, status = Open3.capture2e(*cmd)
    raise "#{cmd.join(' ')}: #{out}" unless status.success?
  end

  # the reader's machine: two repos to watch, a clone source for URL, an editor that fills .env
  def prepare(src, home, url)
    %w[storefront payments-api].each do |name|
      sh("git", "init", "-q", "-b", "main", "#{home}/projects/#{name}")
      sh("git", "-C", "#{home}/projects/#{name}", "-c", "user.name=Dev Example", "-c", "user.email=dev@example.com",
         "commit", "-q", "--allow-empty", "-m", "first commit")
    end
    sh("git", "clone", "-q", "--bare", src, "#{home}/origin.git")
    sh("git", "-C", "#{home}/origin.git", "update-ref", "refs/heads/main", "HEAD")
    sh("git", "-C", "#{home}/origin.git", "symbolic-ref", "HEAD", "refs/heads/main")
    sh("git", "config", "--global", "url.file://#{home}/origin.git.insteadOf", url)
    FileUtils.mkdir_p("#{home}/.local/bin")
    File.write("#{home}/.gitignore_global", "")
    File.write("#{home}/fill", "#!/usr/bin/env ruby\n#{fill_source(home)}", perm: 0o755)
  end

  # .env's values in the order a reader is asked for them: the quickstart's five, then (a second run) group 3
  def env_values(home)
    state = "#{home}/.local/state/busyyaks"
    [{ "PROJECTS_ROOT" => "#{home}/projects", "GIT_EXCLUDES_FILE" => "#{home}/.gitignore_global",
       "LAUNCHER_RUN_DIR" => "#{state}/run", "TEAM_TERMINAL_URL" => "http://127.0.0.1:8080/",
       "SSH_ATTACH_TEMPLATE" => '"ssh -t devbox tmux attach -t {session}"', },
     { "LAUNCHER_STATE_DIR" => "#{state}/launcher", "CLAUDE_SESSIONS_DIR" => "#{home}/.claude/sessions" },]
  end

  # the editor: fills the first set still empty in the file and prints what it filled
  def fill_source(home)
    <<~RUBY
      sets = #{env_values(home).inspect}
      text = File.read(ARGV[0])
      set = sets.find { |s| text.match?(/^\#{s.keys.first}=$/) } or abort "fill: nothing left to fill in \#{ARGV[0]}"
      set.each do |key, value|
        text.sub!(/^\#{key}=.*$/) { "\#{key}=\#{value}" } or abort "fill: no \#{key}= line in \#{ARGV[0]}"
        puts "\\e[36m\#{key}\\e[0m=\#{value}"
      end
      File.write(ARGV[0], text)
    RUBY
  end

  # README § Quickstart's own lines, so the recording cannot drift from it
  def quickstart(src)
    block = File.read(File.join(src, "README.md"))[/^<!-- quickstart:start.*?^```bash\n(.*?)^```$/m, 1]
    raise "README.md has no quickstart block" unless block

    block.lines.map(&:strip).reject { |l| l.empty? || l.start_with?("#") }
  end

  # the recording types the quickstart's own clone line, so the URL it redirects is that line's
  def clone_url(lines)
    lines.first[/\Agit clone (\S+) /, 1] or raise "the quickstart does not start with git clone <url>"
  end

  def main(src)
    unless ENV["BUSYYAKS_DISPOSABLE_HOST"] == "1"
      raise "BUSYYAKS_DISPOSABLE_HOST=1 not set: this writes the user's git config and installs systemd units " \
            "(scripts/ci/machine-run only)"
    end

    home = Dir.home
    artifacts = ENV.fetch("CI_ARTIFACTS")
    FileUtils.mkdir_p(artifacts)
    lines = quickstart(src)
    prepare(src, home, clone_url(lines))
    ENV["EDITOR"] = "#{home}/fill"
    ENV["PATH"] = "#{home}/.local/bin:#{ENV.fetch('PATH')}"
    up = lines.index { |l| l.start_with?("docker compose up ") }
    raise "the quickstart has no compose up line" unless up

    record("#{artifacts}/install.cast", home, lines[0...up])
    # then, as README § Quickstart goes on: .env group 3, the collector, the launcher, the yaks link
    start = [lines[up], "$EDITOR .env", "deploy/install-collector.sh", "deploy/install-launcher.sh",
             'ln -s "$PWD/bin/yaks" ~/.local/bin/yaks', "yaks server status",]
    record("#{artifacts}/start.cast", "#{home}/busyyaks", start)
  end

  def record(path, dir, commands)
    cast = Cast.new(path, dir)
    commands.each { |c| cast.run(c) }
    cast.finish
    puts "terminal: #{File.basename(path)} #{File.size(path)} bytes"
  end
end

ReadmeTerminal.main(ARGV.fetch(0)) if $PROGRAM_NAME == __FILE__
