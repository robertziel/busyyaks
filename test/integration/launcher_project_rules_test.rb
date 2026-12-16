# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/launcher_case"
require_relative "../../lib/busyyaks/agent_presets"
require_relative "../support/auto_loaded"

# A project's own layer, read off its repo by the launcher: .busyyaks/skills, its rules per agent type (the project page's
# Settings tab), .busyyaks/agents.yml.
class LauncherProjectRulesTest < Minitest::Test
  include LauncherCase

  # a repo's own layer: agents/<type>.md (an addition for that type) + one on-demand skill
  def project_skill(repo, type:)
    base = File.join(@projects, repo, ".busyyaks/skills")
    FileUtils.mkdir_p(File.join(base, "agents"))
    File.write(File.join(base, "agents/#{type}.md"), "Run make deploy.\n")
    FileUtils.mkdir_p(File.join(base, "deploy"))
    File.write(File.join(base, "deploy/SKILL.md"), "---\nname: deploy\ndescription: how this repo deploys\n---\nDetails.\n")
  end

  # a TRUSTED repo's own .busyyaks skills load: its agents/<type>.md after busyyaks's, its skills on demand
  def test_a_trusted_repos_own_skills_load
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    project_skill("fresh", type: "lead")
    r = launch("fresh")
    assert r["ok"], r.inspect
    assert_equal "loaded", r["project_skills"]
    assert_equal [%w[agents/lead start], %w[deploy on_demand]], r["skills"].select { |k|
 k["source"] == "project" }.map { |k| k.values_at("name", "load") }
    entry = File.read(File.join(@base, "state/skills/by_fresh_s/skills/session/SKILL.md"))
    assert_operator entry.index("## Agent type lead (busyyaks)"), :<,
entry.index("## Agent type lead (project)\n\nRun make deploy.")
    assert_includes entry, "- `busyyaks:deploy` (project): how this repo deploys"
  end

  # the operator: "a session busyyaks launches as <type> gets that type's rules for this project". The real
  # bin/launcher, a Claude Code launcher: the repo's agents/lead.md is the type's last part of the entry skill of the
  # plugin dir THIS session is started with (--plugin-dir); another type's file is not in it
  def test_a_session_busyyaks_launches_as_lead_gets_that_types_rules_for_this_project
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    agent_rule("fresh", "lead", "Always run make e2e before a handoff.\n")
    agent_rule("fresh", "worker", "Workers only: screenshots on the card.\n")
    r = launch("fresh")
    assert r["ok"], r.inspect
    assert_equal %w[core agents/lead agents/lead critic design github-reviewer] +
                     %w[implement pr-description pr-picture qa reviewer security session],
                 r["skills"].map { |k| k["name"] }
    assert_equal "project", r["skills"][2]["source"]
    stage = File.join(@base, "state/skills/by_fresh_s")
    assert_includes File.read(File.join(@base, "command")), "--plugin-dir #{stage}"
    entry = File.read(File.join(stage, "skills/session/SKILL.md"))
    assert_includes entry, "## Agent type lead (project)\n\nAlways run make e2e before a handoff."
    assert_operator entry.index("## Agent type lead (busyyaks)"), :<, entry.index("## Agent type lead (project)")
    refute_includes entry, "Workers only"
  end

  # the operator: "bound to the project, but that does NOT mean any session in the directory reads them … the
  # busyyaks skill is loaded by the application when the web application starts the session, never from the terminal".
  # The rule is a file of the repo under .busyyaks/, which no CLI reads on its own; a launch copies it into the
  # session's staged skill (the launcher's state dir, 0700) and names that stage on the command line — the only way
  # it reaches an agent. The launch writes nothing into the repo, and nothing user-wide.
  def test_a_session_started_from_the_terminal_in_the_projects_directory_gets_none_of_the_projects_agent_rules
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    agent_rule("fresh", "lead", "Always run make e2e before a handoff.\n")
    repo = File.join(@projects, "fresh")
    before = Dir.glob("**/*", File::FNM_DOTMATCH, base: repo).sort
    r = launch("fresh")
    assert r["ok"], r.inspect
    assert_equal before, Dir.glob("**/*", File::FNM_DOTMATCH, base: repo).sort, "the launch writes nothing into the repo"
    assert_empty(AUTO_LOADED.select { File.exist?(File.join(repo, _1)) }, "no file a CLI reads on its own")
    stage = File.join(@base, "state/skills/by_fresh_s")
    assert_equal [File.join(stage, "skills/session/SKILL.md"), rule_file("fresh", "lead")].sort,
                 holding("Always run make e2e before a handoff."),
                 "the repo's .busyyaks file and the launched session's stage: no home dir, no log, no typed command"
    assert_equal 0o700, File.stat(stage).mode & 0o777
    assert_empty Dir.children(@home), "nothing user-wide: the launcher's HOME is untouched"
    # what makes the launched session read it — and what a session typed in a terminal does not have
    command = File.read(File.join(@base, "command"))
    assert_includes command, "--plugin-dir #{stage}"
    assert_includes command, "/busyyaks:session"
  end

  # the Settings tab asks the launcher what a launch does with the repo's layer (its own trust decision and checks),
  # starting nothing: none · loaded · left: <why> · the refusal a launch would give
  def test_the_launcher_says_what_a_launch_does_with_the_projects_layer
    settings = { "id" => 1, "doc" => AGENTS }
    op = ->(name) { ask("op" => "project_skills", "path" => "/projects/#{name}", "settings" => settings) }
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    r = op.("fresh")
    assert_equal [true, "none", false], r.values_at("ok", "project_skills", "checkout")
    assert_equal %w[lead plain team worker], r["budget"].keys.sort
    room = r["budget"]["lead"]
    assert_operator room, :<, 32_768, "max_start_bytes less busyyaks's own core + agents/lead.md"
    agent_rule("fresh", "lead", "Run make e2e.\n")
    assert_equal "loaded", op.("fresh")["project_skills"]
    # a file that would push the lead's entry skill over max_start_bytes: that launch is refused, and the op says so
    agent_rule("fresh", "lead", "x" * (room + 1))
    r = op.("fresh")
    assert_equal [false, 422], r.values_at("ok", "status")
    assert_match(/\Askills: agent type lead: core \+ agents\/lead.md are \d+ bytes, over skills.max_start_bytes/, r["error"])
    assert_match(/\Askills: agent type lead: /, launch("fresh")["error"])
    agent_rule("fresh", "lead", "Run make e2e.\n")
    planted("planted")
    agent_rule("planted", "lead", "Run make e2e.\n")
    assert_match(/\Aleft: .* is not in config\/busyyaks.yml launch.trusted_paths/, op.("planted")["project_skills"])
    agent_rule("fresh", "boss", "x\n")
    r = op.("fresh")
    assert_equal false, r["ok"]
    assert_match(%r{\Askills: .*agents/boss\.md: boss is not an agent type}, r["error"])
    assert_match(/settings \{id, doc\} are required/, ask("op" => "project_skills", "path" => "/projects/fresh")["error"])
    refute_includes tmux_calls, "new-session"
    refute File.exist?(File.join(@base, "state/skills/by_fresh_s")), "nothing staged"
  end

  # Settings → Agent rules reads busyyaks's own layers from the launcher: the HOST checkout it launches from, read at
  # every ask (an edit there shows at once), in the order a launch stages them, nothing started
  def test_the_operator_reads_every_global_markdown_from_the_checkout_the_launcher_launches_from
    settings = { "id" => 1, "doc" => AGENTS }
    r = ask("op" => "skills_layers", "settings" => settings)
    assert r["ok"], r.inspect
    assert_equal %w[skills/busyyaks/core/SKILL.md skills/busyyaks/agents/lead.md], r.dig("types", "lead", "start")
    assert_equal %w[critic design github-reviewer implement] +
                     %w[pr-description pr-picture qa reviewer security], r.dig("types", "lead", "on_demand")
    lead = r["files"].find { _1["path"] == "skills/busyyaks/agents/lead.md" }
    assert_equal [File.read(File.join(@co, "skills/busyyaks/agents/lead.md")), "busyyaks", "agent", "start"],
                 lead.values_at("text", "source", "kind", "load")
    assert_includes r["creatable"], "skills/busyyaks/agents/plain.md"
    # this sandbox's checkout is not under its PROJECTS_ROOT: the writer could not save there — said, never guessed
    assert_nil r.dig("checkout", "mount")
    assert_match(/is not under PROJECTS_ROOT #{Regexp.escape(@projects)}: the writer service cannot write it/,
                 r.dig("checkout", "error"))
    File.write(File.join(@co, "skills/busyyaks/agents/lead.md"), "# Lead\n\nEDITED ON THE HOST\n")
    lead = ask("op" => "skills_layers", "settings" => settings)["files"].find { _1["path"].end_with?("agents/lead.md") }
    assert_equal "# Lead\n\nEDITED ON THE HOST\n", lead["text"]
    FileUtils.rm_rf(File.join(@co, "skills/busyyaks/core"))
    r = ask("op" => "skills_layers", "settings" => settings)
    assert_equal [false, 422], r.values_at("ok", "status")
    assert_match(%r{\Askills: .*core/SKILL.md missing}, r["error"])
    refute_includes tmux_calls, "new-session"
  end

  # an UNTRUSTED repo's .busyyaks skills are left (never read); the launch runs on busyyaks's and says why
  def test_an_untrusted_repos_skills_are_left
    planted("planted")
    project_skill("planted", type: "lead")
    r = launch("planted")
    assert r["ok"], r.inspect
    assert_match(/\Aleft: .* is not in config\/busyyaks.yml launch.trusted_paths/, r["project_skills"])
    refute(r["skills"].any? { |k| k["source"] == "project" })
  end

  # the agent settings with the copywriter preset added (opt-in, under the lead, on the lead's launchers)
  def with_copywriter
    preset = Busyyaks::AgentPresets.load!.find { |p| p["key"] == "copywriter" }
    lead = AGENTS["agent_types"].find { |t| t["key"] == "lead" }
    # a preset names no model: the operator picks one per harness before the save
    copywriter = Busyyaks::AgentPresets.type(preset, launchers: lead["launchers"])
                                       .merge("model" => { "fullclaude" => "sonnet", "localclaude" => "gw-small" })
    AGENTS.merge("agent_types" => AGENTS["agent_types"] + [copywriter])
  end

  def agents_file(repo, text) = File.write(File.join(@projects, repo, ".busyyaks/agents.yml"), text)

  def under_lead(dir, session, type, doc, over = {})
    ask({ "op" => "launch", "path" => "/projects/#{dir}", "launcher" => "fullclaude", "session" => session,
          "type" => type, "lead" => "by_#{dir}_s", "settings" => { "id" => 2, "doc" => doc },
          "vars" => { "slug" => dir, "session" => session, "agent" => "a", "type" => type, "cards" => "-" }, }.merge(over))
  end

  # the real bin/launcher reads the repo's .busyyaks/agents.yml itself (its own trust decision) — a role's
  # brief follows its type's parts in the staged entry skill; an opt-in type starts only on a board that uses it; a
  # role from an untrusted repo, a role of another type, an invalid file: refused before tmux
  def test_a_board_role_and_an_opt_in_type_reach_the_session_only_as_the_repos_file_says
    ask("op" => "create", "root" => "/projects", "name" => "fresh", "url" => "")
    doc = with_copywriter
    agent_rule("fresh", "changelog", "Changelog role: one entry per card under Unreleased.\n")
    agents_file("fresh", "roles:\n  changelog: {label: Changelog writer, like: worker}\n")
    a = ask("op" => "project_agents", "path" => "/projects/fresh", "settings" => { "id" => 2, "doc" => doc })
    assert_equal ["loaded", ["copywriter"], { "label" => "Changelog writer", "like" => "worker" }],
                 [a["state"], a["opt_in"], a.dig("agents", "roles", "changelog")]
    r = launch_lead_on(doc)
    assert r["ok"], r.inspect
    File.write(File.join(@base, "alive"), "=by_fresh_s\n")
    File.write(@tmux_log, "")
    assert_what_the_boards_file_does_not_name_is_refused(doc)
    r = under_lead("fresh", "by_w1", "worker", doc, "role" => "changelog")
    assert r["ok"], r.inspect
    assert_equal "changelog", r["role"]
    assert_includes r["skills"].map { |k| k["name"] }, "agents/changelog"
    entry = File.read(File.join(@base, "state/skills/by_w1/skills/session/SKILL.md"))
    assert_includes entry, "## Agent role changelog (project)\n\nChangelog role: one entry per card under Unreleased."
    assert_operator entry.index("## Agent type worker (busyyaks)"), :<, entry.index("## Agent role changelog (project)")
    assert_match(/launched by_w1 \(worker role changelog\//, File.read(@log))
    agents_file("fresh", "use: [copywriter]\nroles:\n  changelog: {label: Changelog writer, like: worker}\n")
    r = under_lead("fresh", "by_c2", "copywriter", doc)
    assert r["ok"], r.inspect
    entry = File.read(File.join(@base, "state/skills/by_c2/skills/session/SKILL.md"))
    assert_includes entry, "## Agent type copywriter (busyyaks)", "the preset's brief ships with busyyaks"
    assert_an_invalid_agents_file_is_refused(doc)
  end

  # the lead of project "fresh", launched on the agent settings `doc`
  def launch_lead_on(doc)
    ask("op" => "launch", "path" => "/projects/fresh", "session" => "by_fresh_s", "type" => "lead",
        "launcher" => "fullclaude", "lead_key" => LEAD_KEY, "settings" => { "id" => 2, "doc" => doc },
        "vars" => { "slug" => "fresh", "session" => "by_fresh_s", "agent" => "a", "type" => "lead", "cards" => "-" })
  end

  def assert_what_the_boards_file_does_not_name_is_refused(doc)
    assert_match(/agent types: agent type copywriter is opt-in and this board does not use it \(.*use: none\)/,
                 under_lead("fresh", "by_c1", "copywriter", doc)["error"])
    assert_match(/role changelog runs as agent type worker/,
                 under_lead("fresh", "by_c1", "copywriter", doc, "role" => "changelog")["error"])
    refute_includes tmux_calls, "new-session", "nothing was started"
  end

  def assert_an_invalid_agents_file_is_refused(doc)
    agents_file("fresh", "colums: {}\n")
    assert_match(/agent types: \.busyyaks\/agents\.yml: unknown keys colums/,
under_lead("fresh", "by_w2", "worker", doc)["error"])
    assert_match(/unknown keys colums/,
                 ask("op" => "project_agents", "path" => "/projects/fresh", "settings" => { "id" => 2, "doc" => doc })["error"])
  end

  def test_an_untrusted_repos_agents_file_is_left_and_its_roles_never_start
    planted("planted")
    agent_rule("planted", "changelog", "Changelog role.\n")
    agents_file("planted", "roles:\n  changelog: {label: Changelog writer, like: worker}\n")
    a = ask("op" => "project_agents", "path" => "/projects/planted", "settings" => { "id" => 1, "doc" => AGENTS })
    assert_match(/\Aleft: .* is not in config\/busyyaks.yml launch.trusted_paths/, a["state"])
    assert_nil a["agents"], "never read"
    r = launch("planted")
    assert r["ok"], r.inspect
    File.write(File.join(@base, "alive"), "=by_planted_s\n")
    r = under_lead("planted", "by_w1", "worker", AGENTS, "role" => "changelog")
    assert_match(%r{agent types: this board's \.busyyaks/agents\.yml is not read \(.* launch.trusted_paths}, r["error"])
    assert_match(/: no session is started for its cards/, r["error"])
  end
end
