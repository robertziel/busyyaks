# frozen_string_literal: true

require "fileutils"
require "json"
require_relative "board_mcp"

module Busyyaks
  # What makes a Pi session a board agent (card 747), per launch and never in the operator's own Pi config (~/.pi): an
  # extension in the session's stage, passed with `-e <stage>/pi/busyyaks.ts`, registers the busyyaks MCP server for
  # that one process (`pi.registerMcpServer`, tools declared directly) with the token read from a 0600 file beside it —
  # never on argv, in the environment or in a log. Measured on Pi 1.5.2 (scripts/harness-lab): a registered server's
  # tool call reaches the server; Pi overwrites its own /proc cmdline (process.title), so its flags cannot be read from
  # /proc as Claude Code's are. The extension therefore writes, when Pi loads it, `loaded.json` = the process's pid and
  # its own argv (process.argv): bin/launcher checks that record names the pane's pi and carries this stage's
  # `--skill` dir and extension. Not proven → the launch is refused.
  # Pure Ruby + stdlib: bin/launcher (host) requires this file alone.
  module PiBoard
    class Invalid < StandardError; end

    DIR = "pi"
    EXTENSION = "busyyaks.ts"
    TOKEN = "token"
    LOADED = "loaded.json"
    LOADED_MAX = 64 * 1024

    module_function

    # the board's endpoint + MCP_BOARD_TOKEN (BoardMcp): the board tools reach only the sessions busyyaks starts
    def mcp!(env)
      BoardMcp.endpoint!(env)
    rescue BoardMcp::Invalid => e
      raise Invalid, e.message
    end

    def dir(stage) = File.join(stage, DIR)
    def extension_path(stage) = File.join(dir(stage), EXTENSION)
    def loaded_path(stage) = File.join(dir(stage), LOADED)

    # Writes <stage>/pi/ (0700): the token (0600) and the extension (0600) → the extension's path
    def stage!(stage, mcp)
      d = dir(stage)
      FileUtils.mkdir_p(d, mode: 0o700)
      File.chmod(0o700, d)
      write(File.join(d, TOKEN), mcp.fetch(:token))
      write(extension_path(stage), extension(d, mcp.fetch(:url)))
      extension_path(stage)
    end

    def write(path, text)
      File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.write(text) }
    end

    # The extension's source: every value a JSON literal (never interpolated as code)
    def extension(dir, url)
      <<~TS
        // busyyaks board session (card 747): written per launch, removed with the session's stage
        import { readFileSync, writeFileSync } from "node:fs";
        const DIR = #{JSON.generate(dir)};
        export default function (pi: any) {
          const token = readFileSync(DIR + "/#{TOKEN}", "utf8").trim();
          pi.registerMcpServer(#{JSON.generate(BoardMcp::NAME)}, {
            url: #{JSON.generate(url)},
            headers: { Authorization: "Bearer " + token },
            exposure: "direct",
          });
          writeFileSync(DIR + "/#{LOADED}", JSON.stringify({ pid: process.pid, argv: process.argv }), { mode: 0o600 });
        }
      TS
    end

    # nil when the record the extension wrote proves the pane's pi runs with this stage, else why.
    # text: loaded.json's text (nil = not written yet); pids: the pane tree's pids; skills: the stage's --skill dir.
    def refusal(text, pids:, stage:, skills:)
      return "Pi did not load #{extension_path(stage)} (no #{LOADED}): its launcher command drops busyyaks's -e" if text.nil?

      rec = JSON.parse(text)
      return "#{loaded_path(stage)} is not an object" unless rec.is_a?(Hash) && rec["argv"].is_a?(Array)
      return "#{loaded_path(stage)} names pid #{rec['pid'].inspect}, not a process in the pane" unless pids.include?(rec["pid"])

      argv = rec["argv"]
      return "its pi runs without its skills: no --skill #{skills}" unless pair?(argv, "--skill", skills)

      nil
    rescue JSON::ParserError
      "#{loaded_path(stage)} is not JSON"
    end

    def pair?(argv, flag, value) = argv.each_cons(2).any? { |a, b| a == flag && b == value }

    # bin/launcher: the record as text, nil when absent (only a regular file, at most LOADED_MAX bytes)
    def read(stage)
      File.open(loaded_path(stage), File::RDONLY | File::NONBLOCK) do |f|
        return nil unless f.stat.file?

        f.read(LOADED_MAX)
      end
    rescue Errno::ENOENT
      nil
    end
  end
end
