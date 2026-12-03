# frozen_string_literal: true

require "fileutils"
require "json"
require_relative "board_mcp"

module Busyyaks
  # What makes an OpenCode session a board agent (card 747), per launch and never in the operator's own OpenCode config:
  # one config file in the session's stage, handed through OPENCODE_CONFIG (a path, no secret) and merged by OpenCode
  # over the user's own (measured on @opencode/cli 2.3.0, scripts/harness-lab): the agent type's model (its TUI takes
  # no model flag), the stage's skills dir, the busyyaks MCP server (its token read by OpenCode from a 0600 file through
  # `{file:…}` — never on argv, in the environment or in a log) and one command that starts the session: its template
  # is the entry skill's text, so `--prompt "/<command> <prompt>"` puts the skill in the first turn for certain (a skill
  # is otherwise only listed to the model). `--standalone` is required: without it OpenCode attaches to a shared
  # background server started with the FIRST session's environment, so every session would run that one's config and
  # token (measured).
  # Pure Ruby + stdlib: bin/launcher (host) requires this file alone.
  module OpenCodeBoard
    class Invalid < StandardError; end

    DIR = "opencode"
    CONFIG = "opencode.json"
    TOKEN = "token"
    VAR = "OPENCODE_CONFIG"
    # What OpenCode expands in a command template — its argument placeholders, a shell command's output (!`cmd`), a
    # file's contents (@path) — and over the whole config's text ({env:VAR}, {file:path}): a skill's text carrying one
    # would be rewritten, run a command or read the launcher's environment or a host file at the start
    PLACEHOLDER = %r{\$(?:ARGUMENTS|\d)|!`|(?<![\w`])@[\w.~/-]|\{(?:env|file):}

    module_function

    # OpenCode loads a repo's own opencode.json and .opencode/ plugins at start, with no trust prompt and no way to turn
    # that off for one run (measured on 2.3.0): a launch of kind opencode runs only in a repo busyyaks trusts. kind: the
    # launcher's; refusal: LaunchTrust.refusal for the repo (nil = trusted) → why the launch is refused, else nil
    def trust_refusal(kind, refusal)
      return nil unless kind == "opencode" && refusal

      "opencode loads a repo's own config and plugins at start, with no trust prompt: it runs only in a repo busyyaks " \
        "trusts (#{refusal})"
    end

    def mcp!(env)
      BoardMcp.endpoint!(env)
    rescue BoardMcp::Invalid => e
      raise Invalid, e.message
    end

    def dir(stage) = File.join(stage, DIR)
    def config_path(stage) = File.join(dir(stage), CONFIG)
    def env(stage) = { VAR => config_path(stage) }

    # A model OpenCode cannot resolve at the session's start — unknown, or its provider not registered yet (a race:
    # 3 of 20 starts, measured on 2.3.0) — silently becomes OpenCode's own free model. Only that provider is enabled
    # for the run (40 of 40 starts kept the model), so the session runs the type's model or none: provider/id required.
    MODEL = %r{\A([A-Za-z0-9][\w.-]*)/\S+\z}
    # In the start command's arguments OpenCode runs !`cmd` as a shell command, unasked (measured on 2.3.0)
    SHELL = "!`"

    # The start prompt: refused when the rendered text holds what OpenCode would run as a shell command
    def prompt!(command, rendered)
      raise Invalid, "the start prompt holds #{SHELL}, which OpenCode runs as a shell command" if rendered&.include?(SHELL)

      rendered ? "/#{command} #{rendered}" : "/#{command}"
    end

    # Writes <stage>/opencode/ (0700): the token and the config (0600) → the env that hands the config to OpenCode.
    # model: the agent type's model on this launcher (provider/id, required); skills: the stage's skills dir;
    # command: the start command's name; entry: the entry skill's text (its SKILL.md)
    def stage!(stage, mcp, model:, skills:, command:, entry:)
      unless model.is_a?(String) && model.match?(MODEL)
        raise Invalid, "an opencode launcher needs a model as provider/id (got #{model.inspect}): OpenCode otherwise " \
                       "runs its own default model unasked"
      end
      if entry.match?(PLACEHOLDER)
        raise Invalid, "the entry skill holds #{entry[PLACEHOLDER]}, which an OpenCode command template expands"
      end

      d = dir(stage)
      FileUtils.mkdir_p(d, mode: 0o700)
      File.chmod(0o700, d)
      token = File.join(d, TOKEN)
      write(token, mcp.fetch(:token))
      write(config_path(stage), JSON.pretty_generate(config(mcp.fetch(:url), token, model: model, skills: skills,
                                                                                    command: command, entry: entry)))
      env(stage)
    end

    def config(url, token_path, model:, skills:, command:, entry:)
      doc = { "skills" => [skills],
              "mcp" => { "servers" => { BoardMcp::NAME => {
                "type" => "remote", "url" => url, "oauth" => false, "codemode" => false,
                "headers" => { "Authorization" => "Bearer {file:#{token_path}}" },
              } } },
              "commands" => { command => { "description" => "Start this busyyaks board session",
                                           "template" => "#{entry}\n\n$ARGUMENTS", } }, }
      { "model" => model, "enabled_providers" => [model[MODEL, 1]] }.merge(doc)
    end

    def write(path, text)
      File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.write(text) }
    end

    # nil when the running process got this launch's config and runs standalone, else why.
    # environ: the process's environment (read as data); argv: its argv
    def refusal(environ, argv, stage)
      want = config_path(stage)
      return "its opencode runs without this launch's #{VAR} (#{want}): its launcher command resets the environment" \
        unless environ[VAR] == want
      return nil if argv.include?("--standalone")

      "its opencode runs without --standalone: it would share another session's server"
    end
  end
end
