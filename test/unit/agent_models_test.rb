# frozen_string_literal: true

require "minitest/autorun"
require "yaml"
require_relative "../../lib/busyyaks/agent_models"
require_relative "../support/refusal"

# the model every agent runs, per (project, type | subagent role, harness) — the global values of the agent
# settings revision, a project's overrides over them, and every refusal (no model, an unknown key, an id the harness
# does not run). Pure: the doc is the suite's fixture (test/fixtures/agents.yml: fullclaude + the localclaude gateway).
class AgentModelsTest < Minitest::Test
  include Refusal

  M = Busyyaks::AgentModels
  DOC = YAML.safe_load_file(File.expand_path("../fixtures/agents.yml", __dir__)).freeze

  def refused(pattern, &) = assert_refused_with(M::Invalid, pattern, &)

  def with_type(key, model)
    DOC.merge("agent_types" => DOC["agent_types"].map { _1["key"] == key ? _1.merge("model" => model) : _1 })
  end

  def test_the_global_models_per_harness
    g = M.global(DOC)
    assert_equal({ "fullclaude" => "opus", "localclaude" => "gw-large" }, g["types"]["worker"])
    assert_equal({ "fullclaude" => "sonnet", "localclaude" => "gw-small" }, g["subagents"]["qa"])
    assert_equal({ "fullclaude" => "haiku", "localclaude" => "gw-small" }, g["subagents"]["supervisor"])
    assert_equal({ "fullclaude" => %w[opus sonnet haiku], "localclaude" => %w[gw-large gw-small] }, M.harnesses(DOC))
    assert_same DOC, M.complete!(DOC)
    # one id for every launcher (the engine's other form) expands to each harness the type runs
    assert_equal({ "fullclaude" => "sonnet", "localclaude" => "sonnet" },
M.global(with_type("plain", "sonnet"))["types"]["plain"])
  end

  def test_a_project_override_wins_and_a_cleared_one_goes_back_to_the_global_value
    ov = { "types" => { "worker" => { "fullclaude" => "sonnet" } }, "subagents" => { "qa" => { "localclaude" => "gw-large" } } }
    eff = M.effective(DOC, ov)
    assert_equal({ "fullclaude" => "sonnet", "localclaude" => "gw-large" }, eff["types"]["worker"], "override on one harness")
    assert_equal({ "fullclaude" => "opus", "localclaude" => "gw-large" }, eff["types"]["lead"], "the rest stay global")
    assert_equal({ "fullclaude" => "sonnet", "localclaude" => "gw-large" }, eff["subagents"]["qa"])
    launch = M.for_launch!(DOC, ov, type: "worker", harness: "fullclaude")
    assert_equal "sonnet", launch[:model]
    assert_equal "sonnet", launch[:subagents]["qa"]
    assert_equal "gw-large", M.for_launch!(DOC, ov, type: "worker", harness: "localclaude")[:subagents]["qa"]
    # cleared: the override's map emptied (the page's "clear") or the key gone → the global value again
    cleared = { "types" => { "worker" => {} }, "subagents" => {} }
    assert_equal({ "types" => {}, "subagents" => {} }, M.overrides!(DOC, cleared), "an empty map is dropped")
    assert_equal "opus", M.for_launch!(DOC, cleared, type: "worker", harness: "fullclaude")[:model]
    assert_equal M.global(DOC), M.effective(DOC, M::EMPTY)
    # the engine config a launch runs on carries the effective map
    applied = M.apply(DOC, ov)
    assert_equal({ "fullclaude" => "sonnet", "localclaude" => "gw-large" },
                 applied["agent_types"].find { _1["key"] == "worker" }["model"])
  end

  def test_an_override_is_refused_for_an_unknown_type_role_harness_or_model
    refused(/override for agent type nope: there is no such agent type/) { M.overrides!(DOC, { "types" => { "nope" => {} } }) }
    refused(/override for subagent nope: there is no such subagent/) { M.overrides!(DOC, { "subagents" => { "nope" => {} } }) }
    refused(/override for agent type worker: it does not run harness hermes/) do
      M.overrides!(DOC, { "types" => { "worker" => { "hermes" => "x" } } })
    end
    refused(/agent type worker on localclaude: opus is not a model the localclaude harness runs \(gw-large, gw-small\)/) do
      M.overrides!(DOC, { "types" => { "worker" => { "localclaude" => "opus" } } })
    end
    refused(/override for subagent qa on fullclaude: no model set/) do
      M.overrides!(DOC, { "subagents" => { "qa" => { "fullclaude" => nil } } })
    end
    refused(/overrides must be \{types: \{…\}, subagents: \{…\}\}/) { M.overrides!(DOC, { "models" => {} }) }
    refused(/overrides.types must be a mapping/) { M.overrides!(DOC, { "types" => [] }) }
  end

  # a type with no model on a harness the engine passes no model flag for (claude_code here): the harness's own
  # pick — the save runs it, naming nothing
  def test_a_save_accepts_a_type_with_no_model_on_a_harness_that_picks_its_own
    d = with_type("worker", { "fullclaude" => "opus", "localclaude" => nil })
    assert_same d, M.complete!(d)
    d = with_type("lead", nil)
    assert_same d, M.complete!(d)
  end

  # an opencode launcher hands its model to the host in the per-run config: a null there can never launch, so the save refuses
  def test_a_save_refuses_a_type_with_no_model_on_an_opencode_launcher
    oc = { "key" => "oc", "label" => "oc", "kind" => "opencode", "command" => "opencode", "args" => [],
           "via_shell" => false, "models" => ["anthropic/claude-x"], }
    doc = { "launchers" => [oc],
            "agent_types" => [{ "key" => "plain", "label" => "Plain", "launchers" => ["oc"], "model" => { "oc" => nil },
                                 "prompt" => nil, "agent_name" => "claude-{session}", "session_name" => "by_{slug}",
                                 "takes" => [], "max" => 0, "max_per_project" => 0, }],
            "subagents" => [], }
    refused(/agent type plain on oc: this launcher hands its model to the host/) { M.complete!(doc) }
    # an opencode type with a model runs
    doc["agent_types"][0]["model"] = { "oc" => "anthropic/claude-x" }
    assert_same doc, M.complete!(doc)
  end

  # The session's own model is Claude Code's rule (no model argument): any other kind needs a role's id,
  # at the save and at a launch of a revision saved before
  def test_a_session_role_is_refused_off_claude_code
    hm = { "key" => "hm", "label" => "hm", "kind" => "hermes", "command" => "hermes", "args" => ["chat"],
           "via_shell" => false, "models" => ["gw-x"], }
    doc = { "launchers" => [hm],
            "agent_types" => [{ "key" => "plain", "label" => "Plain", "launchers" => ["hm"], "model" => { "hm" => "gw-x" },
                                 "prompt" => nil, "agent_name" => "claude-{session}", "session_name" => "by_{slug}",
                                 "takes" => [], "max" => 0, "max_per_project" => 0, }],
            "subagents" => [{ "key" => "qa", "model" => { "hm" => M::SESSION } }], }
    refused(/subagent qa on hm: @session \(the session's own model\) is for a claude_code launcher only; a hermes/) do
      M.complete!(doc)
    end
    refused(/subagent qa on hm: @session .* for a claude_code launcher only/) do
      M.for_launch!(doc, M::EMPTY, type: "plain", harness: "hm")
    end
  end

  def test_an_agy_launcher_allows_a_null_type_model_and_refuses_session_on_subagents
    agy = { "key" => "agy", "label" => "agy", "kind" => "agy", "command" => "agy", "args" => [],
            "via_shell" => false, "models" => ["gemini-4-neon-high"], }
    doc = { "launchers" => [agy],
            "agent_types" => [{ "key" => "plain", "label" => "Plain", "launchers" => ["agy"], "model" => { "agy" => nil },
                                 "prompt" => nil, "agent_name" => "agy-{session}", "session_name" => "by_{slug}",
                                 "takes" => [], "max" => 0, "max_per_project" => 0, }],
            "subagents" => [{ "key" => "qa", "model" => { "agy" => "gemini-4-neon-high" } }], }
    assert_same doc, M.complete!(doc)
    assert_nil M.for_launch!(doc, M::EMPTY, type: "plain", harness: "agy")[:model]
    bad = doc.merge("subagents" => [{ "key" => "qa", "model" => { "agy" => M::SESSION } }])
    refused(/subagent qa on agy: @session .* for a claude_code launcher only; a agy/) { M.complete!(bad) }
  end

  def test_a_save_is_refused_naming_a_type_or_role_with_no_model_or_one_its_harness_does_not_run
    refused(/agent type worker on localclaude: opus is not a model the localclaude harness runs/) do
      M.complete!(with_type("worker", { "fullclaude" => "opus", "localclaude" => "opus" }))
    end
    subs = DOC["subagents"].map {
 _1["key"] == "qa" ? _1.merge("model" => { "fullclaude" => nil, "localclaude" => "gw-small" }) : _1 }
    refused(/subagent qa on fullclaude: no model set/) { M.complete!(DOC.merge("subagents" => subs)) }
    # The session's own model is a pick of its own on a claude_code launcher, never an unset role
    subs = DOC["subagents"].map {
 _1["key"] == "qa" ? _1.merge("model" => { "fullclaude" => M::SESSION, "localclaude" => "gw-small" }) : _1 }
    assert M.complete!(DOC.merge("subagents" => subs))
    none = DOC.merge("launchers" => DOC["launchers"].map { _1.merge("models" => []) })
    refused(/launcher fullclaude: list the model ids its harness runs/) { M.complete!(none) }
  end

  # a type with no model: the harness's own pick — its argv carries no model flag and the launch runs
  def test_a_launch_of_a_type_with_no_model_runs_the_harness_own_pick
    seeded = with_type("worker", { "fullclaude" => nil, "localclaude" => "gw-large" })
    launch = M.for_launch!(seeded, M::EMPTY, type: "worker", harness: "fullclaude")
    assert_nil launch[:model], "nil model: the engine passes no model flag"
    assert_equal "gw-large", M.for_launch!(seeded, M::EMPTY, type: "worker", harness: "localclaude")[:model]
    # a project override fills it for that project only
    ov = { "types" => { "worker" => { "fullclaude" => "sonnet" } } }
    assert_equal "sonnet", M.for_launch!(seeded, ov, type: "worker", harness: "fullclaude")[:model]
    subs = DOC["subagents"].map {
 _1["key"] == "critic" ? _1.merge("model" => { "fullclaude" => nil, "localclaude" => nil }) : _1 }
    refused(/subagent critic has no model on fullclaude/) do
      M.for_launch!(DOC.merge("subagents" => subs), M::EMPTY, type: "lead", harness: "fullclaude")
    end
    # A @session role launches as nil — dispatched with no model argument, the session's own model
    subs = DOC["subagents"].map {
 _1["key"] == "critic" ? _1.merge("model" => { "fullclaude" => M::SESSION, "localclaude" => "gw-small" }) : _1 }
    launch = M.for_launch!(DOC.merge("subagents" => subs), M::EMPTY, type: "lead", harness: "fullclaude")
    assert_nil launch[:subagents].fetch("critic")
    assert_equal "sonnet", launch[:subagents].fetch("qa")
    refused(/override for subagent critic on fullclaude: "@session" is not a model id/) do
      M.for_launch!(DOC, { "subagents" => { "critic" => { "fullclaude" => M::SESSION } } }, type: "lead", harness: "fullclaude")
    end
    refused(/agent type lead does not run harness hermes/) { M.for_launch!(DOC, M::EMPTY, type: "lead", harness: "hermes") }
  end

  def test_the_shape_of_the_model_keys
    refused(/launcher fullclaude: models must be a list of distinct model ids/) do
      M.shape!(DOC.merge("launchers" => DOC["launchers"].map { _1.except("models") }))
    end
    refused(/launcher fullclaude: models must be a list of distinct/) do
      M.shape!(DOC.merge("launchers" => DOC["launchers"].map { _1.merge("models" => %w[opus opus]) }))
    end
    refused(/subagents must be a list of \{key, model\}/) { M.shape!(DOC.except("subagents")) }
    refused(/subagents: qa is listed twice/) { M.shape!(DOC.merge("subagents" => DOC["subagents"] + [DOC["subagents"][0]])) }
    refused(/subagents: worker is an agent type's key too/) do
      M.shape!(DOC.merge("subagents" => [{ "key" => "worker", "model" => { "fullclaude" => nil, "localclaude" => nil } }]))
    end
    refused(/subagent qa: model must map each harness \(fullclaude, localclaude\)/) do
      M.shape!(DOC.merge("subagents" => [{ "key" => "qa", "model" => { "fullclaude" => "sonnet" } }]))
    end
    refused(/subagent qa on fullclaude: "a b" is not a model id/) do
      M.shape!(DOC.merge("subagents" => [{ "key" => "qa", "model" => { "fullclaude" => "a b", "localclaude" => nil } }]))
    end
    assert M.shape!(DOC.merge("subagents" => [{ "key" => "qa", "model" => { "fullclaude" => nil, "localclaude" => nil } }])),
           "a seeded revision (no model chosen yet) loads; its launches are refused per pair"
  end

  # a Hugging Face Org/Name id (what vLLM, SGLang and Hermes name a model by) is an id; a leading "/" or "-" is not
  def test_an_org_name_id_is_a_model_id_and_a_path_or_an_option_is_not
    v = M.view(DOC)
    hf = "Qwen/Qwen3.8-Flash-Next-SGLang"
    d = M.with(DOC, v.merge("harnesses" => v["harnesses"].merge("localclaude" => [hf]),
                            "types" => v["types"].transform_values { _1.merge("localclaude" => hf) },
                            "subagents" => v["subagents"].transform_values { _1.merge("localclaude" => hf) }))
    assert_same d, M.complete!(d)
    assert_equal hf, M.global(d)["subagents"]["qa"]["localclaude"]
    %w[/models/x -m].each do |bad|
      refused(/subagent qa on fullclaude: "#{bad}" is not a model id/) do
        M.shape!(DOC.merge("subagents" => [{ "key" => "qa", "model" => { "fullclaude" => bad, "localclaude" => nil } }]))
      end
    end
  end

  def test_the_view_bin_model_settings_shows_and_imports
    v = M.view(DOC)
    assert_equal %w[harnesses subagents types], v.keys.sort
    assert_equal M.global(DOC), M.with(DOC, v).then { M.global(_1) }, "show → import changes nothing"
    v2 = v.merge("types" => v["types"].merge("team" => { "fullclaude" => "haiku", "localclaude" => "gw-small" }),
                 "subagents" => { "qa" => { "fullclaude" => "opus", "localclaude" => "gw-large" } })
    d = M.with(DOC, v2)
    assert_equal({ "fullclaude" => "haiku", "localclaude" => "gw-small" }, M.global(d)["types"]["team"])
    assert_equal [{ "key" => "qa", "model" => { "fullclaude" => "opus", "localclaude" => "gw-large" } }], d["subagents"]
    refused(/no launcher hermes, agent type nope in the agent settings/) do
      M.with(DOC, v.merge("harnesses" => { "hermes" => [] }, "types" => { "nope" => {} }))
    end
    refused(/models must be exactly \{harnesses, types, subagents\}/) { M.with(DOC, { "types" => {} }) }
  end

  def test_placeholders_render_the_roles_id
    assert_equal 'with `model: "sonnet"` and haiku', M.render('with `model: "{{model:qa}}"` and {{model:supervisor}}',
                                                             { "qa" => "sonnet", "supervisor" => "haiku" })
    refused(/\{\{model:nope\}\}: no subagent nope \(qa\)/) { M.render("{{model:nope}}", { "qa" => "sonnet" }) }
    # a skill file that is not UTF-8 is refused (the launch says why), never an ArgumentError out of the launcher
    bad = "caf\xE9 {{model:qa}}".dup.force_encoding(Encoding::UTF_8)
    refused(/a skill file is not valid UTF-8/) { M.render(bad, { "qa" => "sonnet" }) }
    refused(/a skill file is not valid UTF-8/) { M.placeholders(bad) }
    assert_nil M.literal('`model: "{{model:qa}}"`')
    assert_match(/names a model \("Haiku"\)/, M.literal("Arm one Haiku supervisor"))
    assert_equal "| subagent | model |\n|---|---|\n| qa | `sonnet` |\n", M.table({ "qa" => "sonnet" })
  end

  # {{model_arg:<role>}} is the whole Agent tool clause — the id quoted, or no model argument for a role on
  # the session's own model; the bare {{model:<role>}} of such a role has nothing to write and is refused, naming it
  def test_the_model_arg_placeholder_writes_the_clause
    subs = { "qa" => "sonnet", "critic" => nil }
    assert_equal 'with `model: "sonnet"`.', M.render("with {{model_arg:qa}}.", subs)
    assert_equal "with no `model` argument (the session's own model).", M.render("with {{model_arg:critic}}.", subs)
    refused(/\{\{model:critic\}\}: subagent critic runs the session's own model here \(no id\): write \{\{model_arg:crit/) do
      M.render("on {{model:critic}}", subs)
    end
    refused(/\{\{model_arg:nope\}\}: no subagent nope/) { M.render("{{model_arg:nope}}", subs) }
    assert_equal %w[qa critic], M.placeholders("{{model_arg:qa}} {{model:critic}}")
    refused(/\{\{model_arg:Bad\}\}: a subagent key must match/) { M.placeholders("{{model_arg:Bad}}") }
    assert_match(/names a model/, M.literal('`model: "{{model_arg:qa}}"`'), "the clause is the placeholder's, never quoted")
    refused(/"@session" is not a model id/) { M.id!("@session", "x", nulls: false) }
    assert_nil M.literal("Dispatch a fresh subagent with {{model_arg:qa}}.")
    assert_equal "| subagent | model |\n|---|---|\n| critic | the session's own (no `model` argument) |\n",
                 M.table({ "critic" => nil })
  end
end
