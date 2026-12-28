# frozen_string_literal: true

require_relative "../../vendor/agents_kanban/ruby/lib/agents_kanban/host_config"

module Busyyaks
  # The model every agent runs: ONE place that reads, checks and resolves them — the launcher, the skills
  # stage, the settings APIs and the project overrides ask this module, nothing else reads a `model`.
  #
  # A model is addressed as (project, type | subagent role, harness). The harness is the LAUNCHER key today
  # (each launcher a different harness, with its own model ids); a later harness rework
  # changes `harnesses` here, never the stored maps.
  #
  # Where each value lives (one place per value):
  #   global    the agent settings revision (AgentSettings): an agent type's `model` (the engine's key: one id, or a map
  #             harness → id), and `subagents` [{key, model: {harness → id}}] — the roles a session dispatches (qa,
  #             reviewer, critic, …). Each launcher lists the ids its harness runs (`models`, busyyaks's own key).
  #   project   ProjectModels revisions: {types: {type → {harness → id}}, subagents: {role → {harness → id}}}, partial.
  # Effective = the project's override for (key, harness) when set, else the global one — the defined inheritance; a
  # pair with neither is refused (at save and at launch), never filled from another.
  #
  # A type's model may be null for the harnesses whose harness runs its own pick (claude_code, hermes, codex, pi:
  # the engine passes no model flag and the harness picks its live default — the engine's own rule: "a gateway
  # launcher picks its own model"). Null is refused for opencode (the host hands its model in the per-run config,
  # so a model is required). A subagent's model may never be null (an unset role, refused at save): the skills
  # stage writes the id into the staged skill text. A role may instead be SESSION ("@session", the operator's explicit
  # pick, never what an unset role becomes) on a claude_code launcher: dispatched with no model argument, it runs the
  # session's own model — Claude Code's rule — so a gateway that swaps its model leaves no pinned id behind. Skills
  # write {{model_arg:<role>}}, the whole clause; {{model:<role>}} is the bare id and refuses a SESSION role at launch.
  #
  # Pure Ruby (the engine's HostConfig for the id alphabet): bin/launcher requires this file alone.
  module AgentModels
    class Invalid < StandardError; end

    SUBAGENTS = "subagents"   # the agent settings doc's key
    MODELS = "models"         # a launcher's (harness's) list of the ids it runs
    KEY = /\A[a-z][a-z0-9_-]{0,31}\z/
    MODEL = AgentsKanban::HostConfig::MODEL
    # A subagent's "the session's own model" (claude_code only) — never a model id (MODEL refuses the @)
    SESSION = "@session"
    # a skill names a subagent's model only as these placeholders; the stage writes them at launch: {{model:<role>}}
    # = the id, {{model_arg:<role>}} = the Agent tool clause (`model: "<id>"`, or no model argument for a null role)
    PLACEHOLDER = /\{\{model(_arg)?:([^}]*)\}\}/
    # what a skill file may NOT say (Skills validates every layer): a model literal in a `model:` argument, or a model
    # family / id by name — the stage, not the file, decides which model a role runs
    LITERAL = /model:\s*["'`](?!\{\{model:)|\b(?:haiku|sonnet|opus)\b|\bclaude-[a-z]+-\d/i
    LEVELS = %w[types subagents].freeze

    module_function

    # {harness key → [ids]} of a doc (a launcher without the key: none listed)
    def harnesses(doc) = doc.fetch("launchers").to_h { |l| [l["key"], Array(l[MODELS])] }

    # The agent settings doc's model keys, checked for SHAPE (any revision, nulls allowed: a revision seeded before the
    # operator chose its models still loads — its launches are refused per pair, see for_launch!)
    def shape!(doc)
      doc.fetch("launchers").each do |l|
        ids = l[MODELS]
        next if ids.is_a?(Array) && ids.all? { |m| m.is_a?(String) && m.match?(MODEL) } && ids.uniq.size == ids.size

        raise Invalid, "launcher #{l['key']}: #{MODELS} must be a list of distinct model ids (#{MODEL.source}) — the " \
                       "ids its harness runs"
      end
      subagents!(doc)
      doc
    end

    def subagents!(doc)
      list = doc[SUBAGENTS]
      raise Invalid, "#{SUBAGENTS} must be a list of {key, model}" unless list.is_a?(Array)

      hs = harnesses(doc).keys
      list.each do |s|
        raise Invalid, "#{SUBAGENTS}[]: each must be exactly {key, model}" unless s.is_a?(Hash) && s.keys.sort == %w[key model]
        raise Invalid, "#{SUBAGENTS}[].key must match #{KEY.source} (got #{s['key'].inspect})" \
          unless s["key"].is_a?(String) && s["key"].match?(KEY)

        map!(s["model"], hs, "subagent #{s['key']}", nulls: true, session: true)
      end
      twice = list.map { |s| s["key"] }.tally.find { |_, n| n > 1 }
      raise Invalid, "#{SUBAGENTS}: #{twice.first} is listed twice" if twice
      clash = list.map { |s| s["key"] } & doc.fetch("agent_types").map { |t| t["key"] }
      raise Invalid, "#{SUBAGENTS}: #{clash.join(', ')} is an agent type's key too" if clash.any?
    end

    def map!(m, harnesses, where, nulls:, session: false)
      raise Invalid, "#{where}: model must map each harness (#{harnesses.join(', ')}) to an id" \
        unless m.is_a?(Hash) && m.keys.sort == harnesses.sort
      m.each { |h, id| id!(id, "#{where} on #{h}", nulls: nulls, session: session) }
    end

    def id!(id, where, nulls:, session: false)
      return if id.nil? && nulls
      return if session && id == SESSION
      return if id.is_a?(String) && id.match?(MODEL)

      raise Invalid, "#{where}: no model set" if id.nil?

      raise Invalid, "#{where}: #{id.inspect} is not a model id (#{MODEL.source})"
    end

    # {"types" => {type → {harness → id | nil}}, "subagents" => {role → {harness → id | nil}}}: the global values,
    # each type over the harnesses it runs (the engine's one-id-for-all expanded), each role over every harness
    def global(doc)
      hs = harnesses(doc).keys
      types = doc.fetch("agent_types").to_h do |t|
        m = t["model"]
        [t["key"], t["launchers"].to_h { |h| [h, m.is_a?(Hash) ? m[h] : m] }]
      end
      subs = doc.fetch(SUBAGENTS, []).to_h { |s| [s["key"], hs.to_h { |h| [h, s["model"][h]] }] }
      { "types" => types, "subagents" => subs }
    end

    # The save rules (Settings, bin/agent-settings import): every launcher lists the ids its harness runs, every type
    # × harness it runs has an id or is null (the harness's own pick — a harness the engine passes no model flag for,
    # e.g. claude_code / hermes / codex / pi; an opencode launcher needs one, its host hands the model in the config),
    # and every role × harness has an id or, on a claude_code launcher, SESSION (the session's own model).
    # → doc; else Invalid naming the first hole.
    def complete!(doc)
      shape!(doc)
      runs = harnesses(doc)
      runs.each { |h, ids| raise Invalid, "launcher #{h}: list the model ids its harness runs (#{MODELS})" if ids.empty? }
      kinds = doc.fetch("launchers").to_h { |l| [l["key"], l["kind"]] }
      global(doc).each do |level, keys|
        keys.each do |k, per|
          per.each do |h, id|
            next if level == "types" && id.nil? && null_ok!(k, h, kinds.fetch(h))
            next if level == "subagents" && id == SESSION && session_ok!(k, h, kinds.fetch(h))

            runs!(runs, h, id, "#{level == 'types' ? 'agent type' : 'subagent'} #{k} on #{h}")
          end
        end
      end
      doc
    end

    # A type with no model: the harness's own pick, on a harness that picks its own
    def null_ok!(key, harness, kind)
      return true if kind_passes_no_model?(kind)

      raise Invalid, "agent type #{key} on #{harness}: this launcher hands its model to the host (an opencode " \
                     "launcher), so a type needs one"
    end

    # A role on the session's own model: dispatched with no model argument, which is Claude Code's rule only
    def session_ok!(key, harness, kind)
      return true if kind == "claude_code"

      raise Invalid, "subagent #{key} on #{harness}: #{SESSION} (the session's own model) is for a claude_code " \
                     "launcher only; a #{kind} launcher needs a model id"
    end

    # The engine passes no model flag for these kinds (its `words` omits the flag for a nil model): the harness picks
    # its live default. opencode hands its model to the host instead (its per-run config), so a null cannot be saved.
    def kind_passes_no_model?(kind) = %w[claude_code hermes codex pi agy].include?(kind)

    def runs!(runs, harness, id, where)
      id!(id, where, nulls: false)
      return if runs.fetch(harness).include?(id)

      raise Invalid, "#{where}: #{id} is not a model the #{harness} harness runs (#{runs.fetch(harness).join(', ')})"
    end

    EMPTY = { "types" => {}, "subagents" => {} }.freeze

    # A project's overrides checked against the global doc: only known types / roles, a harness the type runs (a role:
    # any harness), an id that harness runs; an empty map is dropped (a cleared override). → the normalized overrides.
    def overrides!(doc, ov)
      raise Invalid, "overrides must be {types: {…}, subagents: {…}}" unless ov.is_a?(Hash) && (ov.keys - LEVELS).empty?

      g = global(doc)
      runs = harnesses(doc)
      LEVELS.to_h do |level|
        given = ov.fetch(level, {})
        raise Invalid, "overrides.#{level} must be a mapping" unless given.is_a?(Hash)

        [level, given.to_h { |k, per| [k, override!(g[level], runs, level, k, per)] }.reject { |_, per| per.empty? }]
      end
    end

    def override!(known, runs, level, key, per)
      what = level == "types" ? "agent type" : "subagent"
      raise Invalid, "override for #{what} #{key}: there is no such #{what}" unless known.key?(key)
      raise Invalid, "override for #{what} #{key}: must map harness → id" unless per.is_a?(Hash)

      per.each do |h, id|
        raise Invalid, "override for #{what} #{key}: it does not run harness #{h}" unless known[key].key?(h)

        runs!(runs, h, id, "override for #{what} #{key} on #{h}")
      end
      per
    end

    # The effective models: global with the project's overrides over it (same shape as global)
    def effective(doc, ov)
      o = overrides!(doc, ov)
      global(doc).to_h do |level, keys|
        [level, keys.to_h { |k, per| [k, per.merge(o[level].fetch(k, {}))] }]
      end
    end

    # The doc with each agent type's `model` the effective map: the engine config a launch runs on
    def apply(doc, ov)
      eff = effective(doc, ov)["types"]
      doc.merge("agent_types" => doc.fetch("agent_types").map { |t| t.merge("model" => eff.fetch(t["key"])) })
    end

    # What one launch runs: {model, subagents: {role → id or nil}} for (type, harness) — a type with no model: nil,
    # the harness's own pick (the engine passes no model flag); a SESSION role: nil, dispatched with no model argument
    # (claude_code only: a revision saved otherwise is refused here too); a role with no model is refused, naming it
    def for_launch!(doc, ov, type:, harness:)
      eff = effective(doc, ov)
      per = eff["types"].fetch(type) { raise Invalid, "no agent type #{type}" }
      raise Invalid, "agent type #{type} does not run harness #{harness}" unless per.key?(harness)

      kind = doc.fetch("launchers").find { |l| l["key"] == harness }&.dig("kind")
      subs = eff["subagents"].to_h do |r, p|
        id = p[harness] or raise Invalid, "subagent #{r} has no model on #{harness}: set it on Settings → Agents & launchers"
        [r, id == SESSION && session_ok!(r, harness, kind) ? nil : id]
      end
      { model: per[harness], subagents: subs }
    end

    SESSION_ARG = "no `model` argument (the session's own model)"

    # A skill text with each placeholder written — subagents: {role → id, or nil = the session's own model}:
    # {{model:<role>}} → the id (a session role refused: the bare id has nothing to say), {{model_arg:<role>}} →
    # `model: "<id>"` or SESSION_ARG; a role the table lacks → Invalid
    def render(text, subagents)
      utf8!(text).gsub(PLACEHOLDER) do
        arg, role = Regexp.last_match.captures
        tag = "{{model#{arg}:#{role}}}"
        id = subagents.fetch(role) { raise Invalid, "#{tag}: no subagent #{role} (#{subagents.keys.join(', ')})" }
        next(id ? "`model: \"#{id}\"`" : SESSION_ARG) if arg
        next id if id

        raise Invalid, "#{tag}: subagent #{role} runs the session's own model here (no id): write {{model_arg:#{role}}}"
      end
    end

    # a skill text that is not UTF-8 is refused (Invalid), never a crash of the launch that stages it
    def utf8!(text)
      raise Invalid, "a skill file is not valid UTF-8" unless text.valid_encoding?

      text
    end

    # The roles a text's placeholders name; a malformed one → Invalid
    def placeholders(text)
      utf8!(text).scan(PLACEHOLDER).map do |arg, r|
        raise Invalid, "{{model#{arg}:#{r}}}: a subagent key must match #{KEY.source}" unless r.match?(KEY)

        r
      end
    end

    # The entry skill's table: which model each subagent role runs in this session
    def table(subagents)
      rows = subagents.map { |r, id| "| #{r} | #{id ? "`#{id}`" : "the session's own (no `model` argument)"} |" }
      "| subagent | model |\n|---|---|\n#{rows.join("\n")}\n"
    end

    # The global models alone, as bin/model-settings shows and imports them: {harnesses: {launcher → [ids]}, types:
    # {type → {launcher → id}}, subagents: {role → {launcher → id}}}
    def view(doc) = { "harnesses" => harnesses(doc) }.merge(global(doc))

    VIEW_KEYS = %w[harnesses types subagents].freeze

    # The agent settings doc with a view's models in it: each launcher's ids, each type's model map, the subagent list
    # (the view's roles, in its order). A launcher or type the doc lacks → Invalid; the save checks the rest.
    def with(doc, v)
      raise Invalid, "models must be exactly {#{VIEW_KEYS.join(', ')}}" unless v.is_a?(Hash) && v.keys.sort == VIEW_KEYS.sort
      raise Invalid, "#{VIEW_KEYS.join(', ')} must each be a mapping" unless v.values.all?(Hash)

      ls = doc.fetch("launchers").map { |l| l["key"] }
      ts = doc.fetch("agent_types").map { |t| t["key"] }
      unknown = (v["harnesses"].keys - ls).map { "launcher #{_1}" } + (v["types"].keys - ts).map { "agent type #{_1}" }
      raise Invalid, "no #{unknown.join(', ')} in the agent settings" if unknown.any?

      doc.merge(
        "launchers" => doc["launchers"].map { |l| l.merge(MODELS => v["harnesses"].fetch(l["key"], l[MODELS])) },
        "agent_types" => doc["agent_types"].map { |t| t.merge("model" => v["types"].fetch(t["key"], t["model"])) },
        SUBAGENTS => v["subagents"].map { |k, m| { "key" => k, "model" => m } }
      )
    end

    # Why a skill text names a model of its own (Skills refuses the file), or nil
    def literal(text)
      m = text.match(LITERAL) or return nil

      "names a model (#{m[0].strip.inspect}): a skill gives a subagent's model only as {{model_arg:<role>}} or {{model:<role>}}"
    end
  end
end
