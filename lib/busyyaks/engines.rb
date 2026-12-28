# frozen_string_literal: true

require "yaml"
require_relative "agent_screen"
require_relative "agent_activity"
require_relative "hermes_board"

module Busyyaks
  # The coding-agent engines: the names the agent_engines collector reports per pane. What an engine IS is
  # configuration — config/engines.yml (committed: `claude` + the collector's names) with a deployment's own
  # `engines:` from config/busyyaks.yml merged over it (new names, or relabels); how a family BEHAVES is code, one
  # class per family: which screen rules read it, whether a busyyaks message may be typed into it. A name the
  # collector reports that is in neither → Unknown (shown as the pane's screen error), never a guessed family.
  # Pure Ruby, no dependencies: bin/launcher (host) requires this file alone.
  module Engines
    class Invalid < StandardError; end

    class Family
      def name = raise(NotImplementedError)
      def rules = raise(NotImplementedError)
      # may a busyyaks message be typed into the pane mid-turn (bin/launcher notify)?
      def typeable? = false
      # typeable only for a process bin/launcher proves it started in queue mode (HermesBoard::Records)
      def typeable_with_proof? = false
      # why a line may not be typed on this screen right now, nil = it may
      def paste_refusal(_screen) = nil
      # what its input holds relative to this line, from a styled capture (HermesBoard.input_state); nil = this family's
      # input is not read: the line is pasted and entered
      def input_state(_ansi, _text) = nil
      def reads_input? = false
      # what a working pane is doing (AgentActivity's verdict), nil = this family's screen does not say; now = the
      # reading's wall-clock time (how long a background wait has lasted)
      def activity(_screen, _now = nil) = nil
    end

    # Claude Code queues a prompt typed mid-turn.
    class ClaudeCode < Family
      def name = "claude"
      def rules = AgentScreen::CLAUDE
      def typeable? = true
      def activity(screen, now = nil) = AgentActivity.claude(screen, now)
    end

    # Hermes cuts the running turn on a typed line in its default mode: typed only into a session busyyaks launched with
    # queue mode, and only while its composer is the plain prompt.
    class Hermes < Family
      def name = "hermes"
      def rules = AgentScreen::HERMES
      def typeable_with_proof? = true
      def paste_refusal(screen) = HermesBoard.paste_refusal(screen)
      def activity(screen, _now = nil) = AgentActivity.hermes(screen)
      def input_state(ansi, text) = HermesBoard.input_state(ansi, text)
      def reads_input? = true
    end

    # Pi keeps a line typed mid-turn as steering for the running turn (measured on 1.5.2: the turn and its answer kept,
    # the line delivered after it), and draws no dialog a paste could answer.
    class Pi < Family
      def name = "pi"
      def rules = AgentScreen::PI
      def typeable? = true
    end

    # OpenCode queues a line typed mid-turn after the running turn (measured on 2.3.0: the turn and its answer kept).
    # A paste never goes onto its permission panel (Enter there is "Allow once").
    class OpenCode < Family
      def name = "opencode"
      def rules = AgentScreen::OPENCODE
      def typeable? = true
      def paste_refusal(screen) = screen.to_s.include?("△ Permission required") ? "its permission panel is open" : nil
    end

    # Codex queues a line typed mid-turn but DISCARDS the running turn's answer (measured on 0.166.0 and 0.169.1; card
    # 597): a line is typed only while its screen reads idle — mid-turn the ping waits (retried), never cuts a turn.
    class Codex < Family
      def name = "codex"
      def rules = AgentScreen::CODEX
      def typeable? = true

      def paste_refusal(screen)
        state = AgentScreen.detect(AgentScreen::CODEX, screen)[:state]
        state == "idle" ? nil : "codex is #{state}: a line typed now would drop its running answer"
      end
    end

    # Antigravity CLI (`agy`): queues a line typed mid-turn (`queuedMessages: "queue"` in its per-session settings;
    # measured on 1.6.4: the running turn's answer is kept and the queued line delivered after). Nothing is pasted onto
    # an open trust or permission prompt (Enter or text there would answer it).
    class Agy < Family
      def name = "agy"
      def rules = AgentScreen::AGY
      def typeable? = true

      def paste_refusal(screen)
        state = AgentScreen.detect(AgentScreen::AGY, screen)[:state]
        state == "blocked" ? "a prompt is open on its screen" : nil
      end
    end

    FAMILIES = [ClaudeCode, Hermes, Pi, OpenCode, Codex, Agy].map(&:new).to_h { |f| [f.name, f] }.freeze
    DEFAULTS_PATH = File.expand_path("../../config/engines.yml", __dir__)
    NAME = /\A[A-Za-z0-9][A-Za-z0-9._-]{0,63}\z/

    Engine = Struct.new(:name, :label, :family, keyword_init: true)

    class Unknown < StandardError; end

    # overrides: the `engines:` mapping of config/busyyaks.yml (nil = the key is absent → config/engines.yml alone).
    def self.load(overrides, defaults_path: DEFAULTS_PATH)
      raise Invalid, "engine defaults not found: #{defaults_path}" unless File.file?(defaults_path)

      defaults = YAML.safe_load_file(defaults_path)
      raise Invalid, "#{defaults_path} must be a non-empty mapping" unless defaults.is_a?(Hash) && defaults.any?
      unless overrides.nil? || overrides.is_a?(Hash)
        raise Invalid, "engines must be a mapping of engine name → {label, family}"
      end

      parse(defaults.merge(overrides || {}))
    end

    def self.parse(value)
      raise Invalid, "engines must be a mapping of engine name → {label, family}" unless value.is_a?(Hash)

      table = value.to_h do |name, e|
        raise Invalid, "engine name #{name.inspect} must match #{NAME.source}" unless name.is_a?(String) && name.match?(NAME)
        unless e.is_a?(Hash) && e.keys.sort == %w[family label]
          raise Invalid, "engine #{name}: must be a mapping with exactly label and family"
        end
        unless e["label"].is_a?(String) && !e["label"].strip.empty?
          raise Invalid, "engine #{name}: label must be a non-empty string"
        end

        family = FAMILIES[e["family"]] or
          raise Invalid, "engine #{name}: unknown family #{e['family'].inspect} (known: #{FAMILIES.keys.join(', ')})"
        [name, Engine.new(name: name, label: e["label"], family: family)]
      end
      Table.new(table)
    end

    class Table
      def initialize(engines) = @engines = engines.freeze
      def names = @engines.keys

      def fetch(name) = @engines.fetch(name.to_s) { raise Unknown, missing(name) }
      def missing(name)
        "engine #{name.to_s.inspect} is not configured (config/busyyaks.yml engines; known: #{names.join(', ')})"
      end

      def known?(name) = @engines.key?(name.to_s)

      # bin/launcher's pane: {label, family} for a known engine, {error} for one that is not configured
      def pane(name) = known?(name) ? { label: fetch(name).label, family: fetch(name).family } : { error: missing(name) }

      # bin/launcher notify: the engines among `names` a message may not be typed into → [[name, why]].
      # proven: bin/launcher holds the record that this session's process runs in queue mode
      def untypeable(names, proven: false)
        names.uniq.filter_map do |n|
          next [n, "not configured"] unless known?(n)

          family = fetch(n).family
          next if family.typeable? || (proven && family.typeable_with_proof?)

          why = family.typeable_with_proof? ? "#{family.name}: not launched by busyyaks in queue mode" : family.name
          [n, "family #{why}"]
        end
      end
    end
  end
end
