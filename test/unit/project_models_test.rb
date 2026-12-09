# frozen_string_literal: true

require "test_helper"
require "busyyaks/project_models_api"
require "busyyaks/agent_settings_api"

# a project's model overrides — revisions per project (base → 409 on stale), checked against the global agent
# settings, read at each launch: the start a board's API makes carries the newest overrides of its project.
class ProjectModelsTest < Minitest::Test
  include DBReset
  include HanamiDb

  API = Busyyaks::ProjectModelsAPI
  ALLOW = YAML.safe_load_file(File.expand_path("../fixtures/busyyaks.yml", __dir__)).dig("launch", "commands").freeze

  def setup
    super
    %w[o-r o-s].each do |slug|
      db[:projects].insert(slug: slug, path: "/projects/#{slug}", remote: "git@github.com:o/#{slug}.git",
                           pr_remote: "git@github.com:o/#{slug}.git", own: true, commits_window: 0, mine_window: 0,
                           dirty: 0, scanned_at: 0)
    end
  end

  def save(doc, base: API.show("o-r", db: db)[1].dig(:revision, :id), slug: "o-r")
    API.save(slug, { "base" => base, "doc" => doc }, by: "op", db: db)
  end

  def test_show_answers_the_global_models_and_no_override_yet
    status, body = API.show("o-r", db: db)
    assert_equal 200, status
    assert_nil body[:revision]
    assert_equal({ "types" => {}, "subagents" => {} }, body[:overrides])
    assert_equal({ "fullclaude" => "opus", "localclaude" => "gw-large" }, body[:global]["types"]["worker"])
    assert_equal({ "fullclaude" => %w[opus sonnet haiku], "localclaude" => %w[gw-large gw-small] }, body[:harnesses])
    assert_equal %w[lead worker team plain], body[:types].map { _1[:key] }
    assert_equal %w[qa reviewer critic security design audit supervisor implement], body[:subagents]
    assert_equal [404, { error: "no project nope" }], API.show("nope", db: db)
  end

  def test_an_override_is_saved_as_a_revision_for_its_project_only_and_a_clear_goes_back_to_global
    status, body = save({ "types" => { "worker" => { "fullclaude" => "sonnet" } }, "subagents" => { "qa" => {} } })
    assert_equal 200, status, body.inspect
    assert_equal({ "types" => { "worker" => { "fullclaude" => "sonnet" } }, "subagents" => {} }, body[:overrides],
                 "an emptied map is dropped")
    assert_equal "op", body[:revision][:author]
    assert_equal({ "types" => {}, "subagents" => {} }, API.show("o-s", db: db)[1][:overrides], "another project: none")
    # the launch reads the newest at each start
    assert_equal body[:revision][:id], Busyyaks::ProjectModels.revision(db, "o-r")["id"]
    status, body = save({ "types" => {}, "subagents" => {} })
    assert_equal 200, status
    assert_equal({ "types" => {}, "subagents" => {} }, body[:overrides], "cleared: every type runs its global model")
    assert_equal 2, body[:history].size, "the earlier revision stays as history"
  end

  def test_a_stale_base_is_a_conflict_and_a_refusal_names_the_cause
    assert_equal 200, save({ "types" => { "lead" => { "fullclaude" => "sonnet" } } }).first
    status, body = save({ "types" => {} }, base: nil)
    assert_equal 409, status
    assert_match(/revision nil is not the newest/, body[:error])
    status, body = save({ "types" => { "nope" => { "fullclaude" => "opus" } } })
    assert_equal [422, "override for agent type nope: there is no such agent type"], [status, body[:error]]
    status, body = save({ "types" => { "worker" => { "localclaude" => "opus" } } })
    assert_equal 422, status
    assert_match(/opus is not a model the localclaude harness runs \(gw-large, gw-small\)/, body[:error])
    assert_equal [422, { error: "body must be an object {base, doc}" }], API.save("o-r", [], by: "op", db: db)
    assert_equal 404, API.save("nope", { "base" => nil, "doc" => {} }, by: "op", db: db).first
    assert_equal 1, db[:project_models].count, "nothing refused was written"
  end

  # the global save: a type with no model on a harness that picks its own (claude_code) is accepted — the harness's
  # own pick; a subagent with no model is refused, naming it (the session's own model is a pick of its own,
  # @session, never what an unset role becomes); an id the harness does not run is refused
  def test_the_global_save_accepts_a_type_without_a_model_and_refuses_a_subagent_without_one
    d = JSON.parse(JSON.generate(AgentSettingsFixture::DOC))
    d["agent_types"].find { _1["key"] == "team" }["model"] = { "fullclaude" => "sonnet", "localclaude" => nil }
    status, body = Busyyaks::AgentSettingsAPI.save({ "base" => Busyyaks::AgentSettings.current_id(db), "doc" => d },
                                                   by: "op", db: db, commands: ALLOW)
    assert_equal 200, status, body.inspect
    d["agent_types"].find { _1["key"] == "team" }["model"] = { "fullclaude" => "sonnet", "localclaude" => "gw-small" }
    d["subagents"].find { _1["key"] == "design" }["model"]["fullclaude"] = nil
    status, body = Busyyaks::AgentSettingsAPI.save({ "base" => Busyyaks::AgentSettings.current_id(db), "doc" => d },
                                                   by: "op", db: db, commands: ALLOW)
    assert_equal [422, "subagent design on fullclaude: no model set"], [status, body[:error]]
    d["subagents"].find { _1["key"] == "design" }["model"]["fullclaude"] = "@session"
    status, body = Busyyaks::AgentSettingsAPI.save({ "base" => Busyyaks::AgentSettings.current_id(db), "doc" => d },
                                                   by: "op", db: db, commands: ALLOW)
    assert_equal 200, status, body.inspect
    d["subagents"].find { _1["key"] == "design" }["model"]["fullclaude"] = "gpt-x"
    status, body = Busyyaks::AgentSettingsAPI.save({ "base" => Busyyaks::AgentSettings.current_id(db), "doc" => d },
                                                   by: "op", db: db, commands: ALLOW)
    assert_equal 422, status
    assert_equal "subagent design on fullclaude: gpt-x is not a model the fullclaude harness runs (opus, sonnet, haiku)",
                 body[:error]
  end

  # the start the board's API makes carries the project's newest overrides (bin/launcher resolves the models)
  # a global save that would leave a project's override dangling is refused naming the project (no launch of it is
  # refused later for a change made on another page); cleared there, the same save goes through
  def test_the_global_save_refuses_what_a_projects_override_still_uses
    assert_equal 200, save({ "types" => { "worker" => { "fullclaude" => "haiku" } }, "subagents" => {} })[0]
    d = JSON.parse(JSON.generate(Busyyaks::AgentSettings.current(db)[:doc]))
    d["launchers"].find { _1["key"] == "fullclaude" }["models"] = %w[opus sonnet]
    d["subagents"].find { _1["key"] == "supervisor" }["model"]["fullclaude"] = "sonnet"
    global = ->(doc) { Busyyaks::AgentSettingsAPI.save({ "base" => Busyyaks::AgentSettings.current_id(db), "doc" => doc },
                                                       by: "op", db: db, commands: ALLOW) }
    status, body = global.call(d)
    assert_equal 422, status
    assert_match(/\Aproject o-r's model overrides would not hold: .*haiku.* clear them on its Settings tab first\z/,
                 body[:error])
    assert_equal 200, save({ "types" => {}, "subagents" => {} })[0]
    assert_equal 200, global.call(d)[0]
  end

  def test_a_launch_carries_its_projects_overrides
    assert_equal 200, save({ "subagents" => { "qa" => { "fullclaude" => "opus" } } }).first
    sent = []
    port = Busyyaks::LauncherClient::LaunchPort.new({ id: 1, doc: {} }, models: Busyyaks::Kanban.models_port(db))
    Busyyaks::LauncherClient.stub(:call, ->(req) { sent << req and { "ok" => true } }) do
      port.start(session: "s", project: { slug: "o-r", path: "/p" }, type: "lead", launcher: "fullclaude", argv: [],
                 prompt_template: nil, vars: {}, lead_key: nil, lead: nil)
      port.start(session: "t", project: { slug: "o-s", path: "/q", pr_remote: "git@github.com:acme/shop.git" }, type: "lead",
                 launcher: "fullclaude", argv: [],
                 prompt_template: nil, vars: {}, lead_key: nil, lead: nil)
    end
    assert_equal({ "types" => {}, "subagents" => { "qa" => { "fullclaude" => "opus" } } }, sent[0][:models]["doc"])
    assert_equal({ "id" => nil, "doc" => { "types" => {}, "subagents" => {} } }, sent[1][:models])
    # the repo a GitHub bot session's token is for (github_bots): where the work is pushed, nil when not on github.com
    assert_equal [nil, "acme/shop"], sent.map { _1[:github_repo] }
  end
end
