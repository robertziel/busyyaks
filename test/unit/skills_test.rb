# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "yaml"
require "json"
require_relative "../../lib/busyyaks/skills"
require_relative "../support/refusal"

# The skills bin/launcher hands each session (lib/busyyaks/skills.rb) — the layer shape
# (core · agents/<type>.md · on-demand dirs) and every refusal, the selection per agent type, the three layers, the
# trust rule, the stage per CLI kind. Host-side code: no app.
class SkillsTest < Minitest::Test
  include Refusal
  S = Busyyaks::Skills
  ROOT = File.expand_path("../..", __dir__)
  TYPES = %w[lead worker team plain].freeze
  SET = S.settings!("max_bytes" => 65_536, "max_start_bytes" => 32_768, "project" => "allow", "local_dir" => nil)

  def setup
    @tmp = Dir.mktmpdir("skills")
    @co = File.join(@tmp, "checkout")
    @repo = File.join(@tmp, "repo")
    FileUtils.mkdir_p([@co, @repo])
  end

  def teardown
    FileUtils.rm_rf(@tmp)
  end

  def skill(dir, name, body = "Body of #{name}.\n", front: { "name" => name, "description" => "about #{name}" })
    FileUtils.mkdir_p(File.join(dir, name))
    File.write(File.join(dir, name, "SKILL.md"), "#{front.to_yaml}---\n#{body}")
  end

  def agent(dir, type, body = "Do the #{type} things.\n")
    FileUtils.mkdir_p(File.join(dir, "agents"))
    File.write(File.join(dir, "agents", "#{type}.md"), body)
  end

  # busyyaks's layer: core + agents/<types>.md + on-demand skills
  def own(agents: %w[lead worker], skills: %w[reviewer])
    dir = File.join(@co, "skills/busyyaks")
    skill(dir, "core")
    agents.each { |t| agent(dir, t) }
    skills.each { |n| skill(dir, n) }
    dir
  end

  def refused(pattern, &) = assert_refused_with(S::Invalid, pattern, &)

  def load_own(settings = SET) = S.busyyaks!(@co, types: TYPES, settings: settings)

  # --- the repo's own skills --------------------------------------------------------------------------------------

  # core says an agent knows its tmux session from its launch prompt (a coi box has no tmux to ask): every
  # prompt busyyaks ships — the template's types and the presets — names it
  def test_every_shipped_launch_prompt_names_the_session
    core = File.read(File.join(ROOT, "skills/busyyaks/core/SKILL.md"))
    assert_match(/the launch prompt names your tmux session/, core)
    types = YAML.safe_load_file(File.join(ROOT, "config/agents.template.yml")).fetch("agent_types") +
            YAML.safe_load_file(File.join(ROOT, "config/agent_presets.yml")).fetch("presets")
    prompts = types.filter_map { |t| [t["key"], t["prompt"]] if t["prompt"] }
    refute_empty prompts
    prompts.each { |key, prompt| assert_includes prompt, "{session}", "#{key}'s prompt names no session" }
  end

  # every template type launches: core for all, agents/<type>.md where busyyaks has one, reviewer on demand
  def test_the_repos_skills_load_for_every_template_type
    layers = S.busyyaks!(ROOT, types: TYPES, settings: SET)
    assert_equal %w[busyyaks], layers.map(&:source)
    own = layers.first
    assert_equal "core", own.core.name
    # + the preset types' briefs (config/agent_presets.yml), staged once a deployment adds the type
    assert_equal %w[copywriter lead researcher team worker], own.agents.keys.sort
    assert_equal %w[critic design github-reviewer implement pr-description pr-picture qa reviewer security],
                 own.skills.map(&:name)
    TYPES.each { |t| S.check_selection!(S.select(layers, t), SET) }
    assert_empty S.select(layers, "plain").parts, "plain = core alone"
  end

  # core teaches the sub-board flow (split, create on the sub-board, the sub-PR base, the epic returns by itself)
  def test_core_teaches_sub_boards
    core = File.read(File.join(ROOT, "skills/busyyaks/core/SKILL.md"))
    assert_match(/^## Sub-boards/, core)
    assert_includes core, "`kanban_split(id, branch, tmux_session, author)`"
    assert_includes core, "`epic.branch`"
    assert_match(/returns BY ITSELF/, core)
    assert_match(/only the\s+operator prioritises them/, core)
  end

  # the PR description standard — the headings, in order, in the skill and in the public template
  # the description is Why, What, Verified (the squash body); everything else is the Details comment
  PR_DESCRIPTION_SECTIONS = ["## Why", "## What", "## Verified"].freeze
  PR_DETAILS_SECTIONS = ["## Summary", "### What impact does this have on the app?", "## Visual", "## When it happens",
                         "## Before / after", "## Code",].freeze
  PR_SECTIONS = (PR_DESCRIPTION_SECTIONS + PR_DETAILS_SECTIONS).freeze

  # the headings of `text` that start with one of PR_SECTIONS, in the order they appear
  def pr_headings(text)
    text.lines.map(&:chomp).filter_map { |l| PR_SECTIONS.find { |h| l == h } }
  end

  def test_the_pr_description_skill_has_every_section_in_order
    skill = File.read(File.join(ROOT, "skills/busyyaks/pr-description/SKILL.md"))
    rows = skill.lines.grep(/\A\| \d+ \| `/).map { _1.split("|")[2].strip.delete("`") }
    assert_equal PR_SECTIONS, rows, "the skill's section table: every heading, in order"
    assert_includes skill, "SVG"
    assert_match(/No GIF or video there/, skill, "public repos: the leak rules win, no video")
  end

  SVG_STYLE_COLOURS = %w[#fff #fafbfd #cfd5e0 #1b2230 #5a6478 #b42318 #fdecea #12703a #e6f5ec #2456b8 #e9f0fd #c98a12
                         #fff5e0].freeze

  # no XML library is in the test bundle: tags must nest and close, attributes are double-quoted, one root
  def assert_well_formed(xml)
    stack = []
    xml.scan(%r{<(/?)([A-Za-z][\w:-]*)((?:\s+[\w:-]+="[^"]*")*)\s*(/?)>}) do |closing, name, _attrs, self_closing|
      next if self_closing == "/"

      if closing == "/"
        assert_equal name, stack.pop, "</#{name}> closes the wrong element"
      else
        stack << name
      end
    end
    assert_empty stack, "unclosed elements"
    assert_equal xml.count("<"), xml.scan(/<[A-Za-z\/]/).size, "a < that is not a tag"
    assert_equal "svg", xml[/\A<(\w+)/, 1]
    assert xml.rstrip.end_with?("</svg>"), "one root"
  end

  def test_the_pr_description_skill_ships_the_svg_style_and_the_media_rules
    dir = File.join(ROOT, "skills/busyyaks/pr-picture")
    description = File.read(File.join(ROOT, "skills/busyyaks/pr-description/SKILL.md")).gsub(/\s+/, " ")
    skill = File.read(File.join(dir, "SKILL.md")).gsub(/\s+/, " ")
    style = File.read(File.join(dir, "svg-style.md"))
    assert_includes skill, "`svg-style.md`"
    assert_includes description, "A mermaid or text diagram does not replace it"
    assert_includes description, "No GIF or video there"
    %w[SVG GIF agg card/<id>-media].each { assert_includes skill, _1 }
    assert_includes skill, "`docs/<topic>-media`"
    assert_includes skill, "no card number in its name"
    assert_match(/raw\.githubusercontent\.com\/<owner>\/<repo>\/<sha>\/<file>\.svg/, skill)
    assert_includes skill, "No GIF or video there"
    svg = style[/```xml\n(.*?)\n```/m, 1] or flunk("svg-style.md has no example")
    assert_well_formed(svg)
    root = svg[/\A<svg\b[^>]*>/] or flunk("the example does not open with <svg>")
    assert_includes root, 'xmlns="http://www.w3.org/2000/svg"'
    assert_includes root, 'width="1200"'
    assert_includes root, 'role="img"'
    assert_match(/aria-label="[^"]{20,}"/, root)
    assert_match(%r{<title>[^<]{3,}</title>}, svg)
    ["HOW IT WORKED", "HOW IT WORKS NOW", "WHY IT MATTERS"].each { refute_includes svg, _1, "the sheet is no layout" }
    refute_match(/<script|<image|<foreignObject|href=|https?:\/\/(?!www\.w3\.org\/2000\/svg")/, svg, "self-contained")
    colours = svg.scan(/#\h{3,6}\b/).uniq
    assert_empty colours - SVG_STYLE_COLOURS, "every colour of the example is one the style table lists"
    SVG_STYLE_COLOURS.each { assert_includes style.split("## Parts").first, _1, "the style table lists #{_1}" }
    assert_empty svg.scan(/font-size="(\d+)"/).flatten.map(&:to_i).select { _1 < 14 }, "smallest text is 14"
  end

  # each picture is drawn for its change, never a relabelled template
  def test_the_svg_style_asks_for_a_picture_drawn_for_the_change
    dir = File.join(ROOT, "skills/busyyaks/pr-picture")
    picture = File.read(File.join(dir, "SKILL.md")).gsub(/\s+/, " ")
    style = File.read(File.join(dir, "svg-style.md")).gsub(/\s+/, " ")
    description = File.read(File.join(ROOT, "skills/busyyaks/pr-description/SKILL.md")).gsub(/\s+/, " ")
    refute_includes style, "Copy the example"
    refute_includes description, "copy its example"
    refute File.exist?(File.join(ROOT, "skills/busyyaks/pr-description/svg-style.md")), "the look lives with pr-picture"
    assert_includes picture, "If this picture, with only its words changed, would fit another PR, it is a template"
    ["lanes", "state diagram", "decision tree", "bars", "## The shape comes from the change"].each do
      assert_includes picture, _1
    end
    assert_includes picture, "**The actual case.**"
    assert_includes picture, "Generic placeholders are refused"
    assert_match(/^dispatch: the worker, /, File.read(File.join(dir, "SKILL.md")))
    assert_includes style, "never copy this sheet's arrangement"
    sheet = File.read(File.join(dir, "svg-style.md"))[/```xml\n(.*?)\n```/m, 1].downcase
    refused = ["outside input", "the reader", "first benefit", "the problem", "the new path", "a step"]
    refused.each { refute_includes sheet, _1, "the parts sheet carries no placeholder step 1 of pr-picture refuses" }
    refused.each { assert_includes picture.downcase, _1, "#{_1} is one of the refused placeholders" }
    assert_includes description, "Load the `pr-picture` skill before making any picture"
    assert_includes description, "derived from this change's own Why and When it happens (the actual case)"
    assert_includes description, "a section text or a picture that would read the same on another PR is a defect"
    reviewer = File.read(File.join(ROOT, "skills/busyyaks/reviewer/SKILL.md")).gsub(/^> ?/, "").gsub(/\s+/, " ")
    assert_includes reviewer, "`pr-picture` skill"
    assert_includes reviewer, "does not show the actual problem of this change is a major finding"
    assert_includes reviewer, "fails the swap test"
  end

  # a heading is exactly the section's name (an author invented a slogan after it), and so is no picture title
  def test_pr_headings_carry_no_headline_or_slogan
    headings = pr_templates.lines.map(&:chomp).grep(/\A\#{2,3} /)
    assert_equal PR_SECTIONS, headings, "every heading of the templates is exactly one section, in order"
    skill = File.read(File.join(ROOT, "skills/busyyaks/pr-description/SKILL.md"))
    rows = skill.lines.grep(/\A\| \d+ \| `/).map { _1.split("|")[2].strip.delete("`") }
    (headings + rows).each do |h|
      refute_match(/headline|:/i, h, "no heading asks for a headline or a slogan: #{h}")
    end
    flat = skill.gsub(/\s+/, " ")
    assert_includes flat, "No slogan in any heading or picture title"
    assert_includes flat, "How a project's allowed_domains is applied"
    style = File.read(File.join(ROOT, "skills/busyyaks/pr-picture/svg-style.md"))
    svg = style[/```xml\n(.*?)\n```/m, 1] or flunk("svg-style.md has no example")
    title = svg[%r{<title>([^<]*)</title>}, 1]
    assert_equal title, svg[%r{<text x="40" y="52"[^>]*>([^<]*)</text>}, 1], "the picture's <title> is its 28 px title"
    assert_includes style, "never a slogan"
  end

  # the description (Why, What, Verified) is short; the other sections are ONE comment (PR_DETAILS_TEMPLATE)
  def pr_templates
    %w[PULL_REQUEST_TEMPLATE PR_DETAILS_TEMPLATE].sum("") { File.read(File.join(ROOT, ".github/#{_1}.md")) }
  end

  def test_the_pr_template_has_every_section_in_order
    description = File.read(File.join(ROOT, ".github/PULL_REQUEST_TEMPLATE.md"))
    details = File.read(File.join(ROOT, ".github/PR_DETAILS_TEMPLATE.md"))
    assert_equal PR_DESCRIPTION_SECTIONS, pr_headings(description), "the description's headings: Why, What, Verified"
    assert_equal PR_DETAILS_SECTIONS, pr_headings(details), "the Details comment's headings: the rest, in order"
    assert_equal "<!-- pr-details -->", details.lines.first.chomp, "the marker the tools find the comment by"
    assert_includes description, "Not verified"
    assert_includes details, "- [ ] `scripts/ci/test.sh all`"
    [description, details].each do |t|
      refute_match(/card #?\d|local-repo|mirror/i, t, "the templates are public: nothing of the private flow")
    end
  end

  def test_the_pr_description_is_short_and_the_details_are_one_comment
    skill = File.read(File.join(ROOT, "skills/busyyaks/pr-description/SKILL.md")).gsub(/\s+/, " ")
    assert_includes skill, "## The Details comment"
    assert_includes skill, "<!-- pr-details -->"
    assert_includes skill, "the PR description minus its first line"
    assert_includes skill, "Never the concatenated branch commits"
    assert_includes skill, "--message \"$(cat <f>)\""
    assert_includes skill, "at most **20 lines**"
    assert_includes skill, "is rebase-merged"
    assert_includes skill, "gh pr merge <n> --squash"
  end

  def test_every_pr_rule_points_at_the_standard
    core = File.read(File.join(ROOT, "skills/busyyaks/core/SKILL.md"))
    assert_includes core, "`pr-description` skill"
    flat_core = core.gsub(/\s+/, " ")
    assert_includes flat_core, "first line · Why · What · Verified", "core names the description"
    assert_includes flat_core, "Summary · What impact does this have on the app? · Visual · When it happens · " \
                               "Before / after · Code", "core names the Details sections in order"
    assert_includes flat_core, "<!-- pr-details -->"
    assert_includes flat_core, "--style squash --title \"…\" --message \"$(cat <f>)\""
    worker = File.read(File.join(ROOT, "skills/busyyaks/agents/worker.md")).gsub(/\s+/, " ")
    assert_match(/description and its Details comment must be complete on the head handed over/, worker)
    assert_match(/Open the PR with the short description of the on-demand `pr-description` skill/, worker)
    reviewer = File.read(File.join(ROOT, "skills/busyyaks/reviewer/SKILL.md"))
    brief = reviewer.gsub(/^> ?/, "").gsub(/\s+/, " ")
    assert_includes brief, "read the PR description AND its Details comment on the head under review against the " \
                           "`pr-description` skill"
    assert_includes brief, "severity major and blocks the handoff"
    assert_includes brief, "a mermaid diagram in its place"
    assert_match(/`pr-description` skill/, File.read(File.join(ROOT, "config/kanban.example.yml")))
    assert_the_pr_rule_in_contributing_and_local
  end

  def assert_the_pr_rule_in_contributing_and_local
    contributing = File.read(File.join(ROOT, "CONTRIBUTING.md"))
    bullet = contributing[/pull request fills in.*?(?=\n- |\n\n)/m]
    parts = bullet.gsub(/\s+/, " ").split(" · ").drop(1)
    names = ["why", "what", "verified", "summary", "what impact this has on the app", "visual", "when it happens",
             "before / after", "code",]
    found = parts.map { |part| names.find { part.match?(/\A#{Regexp.escape(_1)}(\z| \(|,)/) } }
    assert_equal names, found, "CONTRIBUTING names the sections in order"
  end

  # card 612: the lead skill carries the rule — never a card's assignee; each card waiting for a worker goes to an
  # idle worker (kanban_assign_worker) or a new one (kanban_spawn); Backlog is not the lead's to hand out
  def test_the_lead_skill_says_the_lead_is_never_an_assignee_and_how_it_dispatches
    lead = File.read(File.join(ROOT, "skills/busyyaks/agents/lead.md"))
    assert_includes lead, "**You are never a card's assignee** (card 612)"
    assert_match(/IDLE worker of the board first — `mcp__busyyaks__kanban_assign_worker\(id,\s+worker_session/, lead)
    assert_match(/else a new one with\s+`mcp__busyyaks__kanban_spawn\(id, type "worker"/, lead)
    assert_includes lead, "`dispatch.idle_workers`"
    assert_match(/Backlog cards are never yours to hand\s+out: only the operator moves them on/, lead)
    refute_match(/never owns or works a card itself/, lead, "the old wording (it owns, for routing) is gone")
  end

  # an acknowledged card is one the operator knows waits; core (every agent type) says never remind about it
  def test_core_tells_every_agent_never_to_remind_the_operator_about_an_acknowledged_card
    core = File.read(File.join(ROOT, "skills/busyyaks/core/SKILL.md"))
    assert_match(/shows `acknowledged` = the operator knows it waits: never remind them of that wait/, core)
    assert_match(/Write only when something new happens/, core)
  end

  # the worker plans and hands the typing to ONE implement subagent per card (its role's model, written at
  # launch), continued for every later fix; the implementer never pushes or touches the board
  def test_the_worker_plans_and_one_implementer_per_card_writes_the_code
    worker = File.read(File.join(ROOT, "skills/busyyaks/agents/worker.md"))
    assert_match(/\*\*Plan, then hand the typing over\*\*/, worker)
    assert_match(/dispatch the on-demand `implement` skill's implementer with that plan/, worker)
    brief = File.read(File.join(ROOT, "skills/busyyaks/implement/SKILL.md"))
    assert_match(/ONE subagent per card with \{\{model_arg:implement\}\},\s+`name: "implement-<card id>"`/, brief)
    assert_match(/CONTINUES that same\s+implementer with `SendMessage`/, brief)
    assert_match(/Never push, never open or edit a PR, never move, comment on or claim a card/, brief)
    staged = Busyyaks::AgentModels.render(brief, { "implement" => "sonnet" })
    assert_match(/with `model: "sonnet"`,\s+`name: "implement-<card id>"`/, staged)
  end

  # card 916: sessions on a host use the host's one login per git host (gh for GitHub, tea for Gitea) and never ask the
  # operator for a token — the rule is in the entry skill of every shipped agent type, with and without this repo's layer
  def test_every_entry_skill_carries_the_git_hosts_rule
    layers = S.busyyaks!(ROOT, types: TYPES, settings: SET)
    TYPES.each do |type|
      entry = S.entry_body(S.select(layers, type), S::ClaudeCode.new, subagents: {})
      assert_includes entry, "## Git hosts (GitHub and Gitea)", type
      hosts = entry[/^## Git hosts \(GitHub and Gitea\)\n.*?(?=^## )/m]
      assert_match(/GitHub → `gh`; Gitea → `tea`/, hosts, type)
      assert_match(/never ask the operator for a token/, hosts, type)
      assert_match(%r{no `gh pr merge`, no `tea pr merge`, no merge call through `gh api` /\s+`tea api`}, entry, type)
      assert_operator entry.bytesize, :<, SET.max_start_bytes, "#{type}: #{entry.bytesize} bytes"
    end
    # with this repo's own .busyyaks/skills layer on top (the worker's)
    sel, = S.plan!(checkout: ROOT, repo: ROOT, type: "worker", types: TYPES, settings: SET, trust_refusal: nil)
    entry = S.entry_body(sel, S::ClaudeCode.new, subagents: {})
    assert_includes entry, "## Git hosts (GitHub and Gitea)"
    assert_operator entry.bytesize, :<, SET.max_start_bytes, "worker + project layer: #{entry.bytesize} bytes"
  end

  # busyyaks's own repo layer (.busyyaks/skills, committed): only additions for agent types, nothing replaced
  def test_the_repos_own_project_layer_loads
    sel, status = S.plan!(checkout: ROOT, repo: ROOT, type: "worker", types: TYPES, settings: SET, trust_refusal: nil)
    assert_equal "loaded", status
    assert_equal [%w[worker busyyaks], %w[worker project]], sel.parts.map { [_1.type, _1.source] }
  end

  # --- settings ----------------------------------------------------------------------------------------------------

  def test_settings_are_required_and_checked
    ok = { "max_bytes" => 1, "max_start_bytes" => 1, "project" => "deny", "local_dir" => "skills-local" }
    assert_equal "skills-local", S.settings!(ok).local_dir
    [nil, ok.except("project"), ok.merge("x" => 1), ok.merge("max_bytes" => 0), ok.merge("max_start_bytes" => "1"),
     ok.merge("project" => "yes"), ok.merge("local_dir" => "/abs"), ok.merge("local_dir" => "../out"),
     ok.merge("local_dir" => "skills/x"),].each do |bad|
      assert_raises(S::Invalid, bad.inspect) { S.settings!(bad) }
    end
  end

  # --- layer refusals ------------------------------------------------------------------------------------------------

  def test_core_is_required_in_busyyaks_layer
    dir = own
    FileUtils.rm_rf(File.join(dir, "core"))
    refused(%r{skills/busyyaks/core/SKILL.md missing \(every session starts with it\)}) { load_own }
    FileUtils.rm_rf(@co)
    refused(%r{skills/busyyaks missing}) { load_own }
  end

  def test_every_layer_shape_refusal
    dir = own
    File.write(File.join(dir, "README.md"), "x")
    refused(/holds directories only/) { load_own }
    FileUtils.rm_f(File.join(dir, "README.md"))
    skill(dir, "Bad_Name")
    refused(/skill name "Bad_Name" must match/) { load_own }
    FileUtils.rm_rf(File.join(dir, "Bad_Name"))
    skill(dir, "session")
    refused(/session is the generated entry skill's name/) { load_own }
  end

  def test_agents_files_are_type_named_md_only
    dir = own
    agent(dir, "boss")
    refused(%r{agents/boss.md: boss is not an agent type \(copywriter, researcher, lead, worker, team, plain\)}) { load_own }
    FileUtils.rm_f(File.join(dir, "agents/boss.md"))
    File.write(File.join(dir, "agents/notes.txt"), "x")
    refused(%r{agents/notes.txt: agents/ holds <agent type>.md files only}) { load_own }
    FileUtils.rm_f(File.join(dir, "agents/notes.txt"))
    FileUtils.mkdir_p(File.join(dir, "agents/team.md"))
    refused(/agents\/ holds <agent type>.md files only/) { load_own }
    FileUtils.rm_rf(File.join(dir, "agents/team.md"))
    File.symlink(File.join(dir, "agents/lead.md"), File.join(dir, "agents/team.md"))
    refused(/agents\/ holds <agent type>.md files only/) { load_own }
    FileUtils.rm_f(File.join(dir, "agents/team.md"))
    File.binwrite(File.join(dir, "agents/team.md"), "\xff\n")
    refused(/team.md is not UTF-8/) { load_own }
  end

  def test_a_skill_holds_regular_md_files_with_exact_frontmatter
    dir = own
    sk = File.join(dir, "reviewer")
    File.write(File.join(sk, "run.sh"), "x")
    refused(/regular .md files only/) { load_own }
    FileUtils.rm_f(File.join(sk, "run.sh"))
    File.symlink(File.join(sk, "SKILL.md"), File.join(sk, "more.md"))
    refused(/regular .md files only/) { load_own }
    FileUtils.rm_f(File.join(sk, "more.md"))
    FileUtils.mkdir_p(File.join(sk, "sub"))
    refused(/regular .md files only/) { load_own }
    FileUtils.rm_rf(File.join(sk, "sub"))
    skill(dir, "reviewer", front: { "name" => "reviewer", "description" => "d", "allowed-tools" => "Bash" })
    refused(/frontmatter must be exactly name \+ description/) { load_own }
    skill(dir, "reviewer", front: { "name" => "other", "description" => "d" })
    refused(/name "other" must be its dir's reviewer/) { load_own }
    File.write(File.join(sk, "SKILL.md"), "no frontmatter\n")
    refused(/no frontmatter/) { load_own }
    File.binwrite(File.join(sk, "SKILL.md"), "---\nname: reviewer\ndescription: \xff\n---\n")
    refused(/not UTF-8/) { load_own }
  end

  def test_size_limits
    dir = own
    small = S.settings!("max_bytes" => 50, "max_start_bytes" => 32_768, "project" => "allow", "local_dir" => nil)
    refused(/over skills.max_bytes 50/) { load_own(small) }
    FileUtils.rm_rf(File.join(dir, "reviewer"))
    FileUtils.rm_rf(File.join(dir, "core"))
    skill(dir, "core", "c\n", front: { "name" => "core", "description" => "d" })
    agent(dir, "lead", "x" * 60)
    refused(%r{agents/lead.md is 60 bytes, over skills.max_bytes 50}) { load_own(small) }
    tight = S.settings!("max_bytes" => 65_536, "max_start_bytes" => 30, "project" => "allow", "local_dir" => nil)
    layers = load_own(tight)
    S.check_selection!(S.select(layers, "plain"), tight) # core alone fits
    refused(%r{agent type lead: core \+ agents/lead.md are 62 bytes, over skills.max_start_bytes 30}) do
      S.check_selection!(S.select(layers, "lead"), tight)
    end
  end

  # --- the deployment's layer ----------------------------------------------------------------------------------------

  def local_set = S.settings!("max_bytes" => 65_536, "max_start_bytes" => 32_768, "project" => "allow",
                              "local_dir" => "skills-local")

  def test_the_deployments_local_dir_adds_agents_and_skills_and_replaces_by_the_same_rule
    own
    local = File.join(@co, "skills-local")
    skill(local, "local-repo")
    agent(local, "worker", "deployment worker rule\n")
    layers = S.busyyaks!(@co, types: TYPES, settings: local_set)
    assert_equal %w[busyyaks deployment], layers.map(&:source)
    sel = S.select(layers, "worker")
    assert_equal [%w[worker busyyaks], %w[worker deployment]], sel.parts.map { [_1.type, _1.source] }
    assert_equal [%w[reviewer busyyaks], %w[local-repo deployment]], sel.skills.map { [_1.name, _1.source] }
    # the override rule is one for every later layer: a deployment skill of a busyyaks name replaces it
    skill(local, "reviewer", "the deployment's review brief\n")
    sel = S.select(S.busyyaks!(@co, types: TYPES, settings: local_set), "worker")
    assert_equal [%w[reviewer deployment busyyaks], %w[local-repo deployment] + [nil]],
                 sel.skills.map { [_1.name, _1.source, _1.replaces] }
    assert_equal [{ kind: "skill", path: "skills/busyyaks/reviewer", source: "busyyaks", by: "deployment" }], sel.replaced
    FileUtils.rm_rf(File.join(local, "reviewer"))
    skill(local, "core")
    refused(/core is busyyaks's core skill, not replaceable by a layer — edit it for every session/) do
      S.busyyaks!(@co, types: TYPES, settings: local_set)
    end
  end

  # --- the override rule (Skills.select) ---------------------------------------------------------------------------

  def test_an_agents_file_adds_by_default_and_replaces_with_mode_replace
    own
    agent(pdir, "lead", "project lead rule\n")
    sel, = plan
    assert_equal [%w[busyyaks add], %w[project add]], sel.parts.map { [_1.source, _1.mode] }
    assert_empty sel.replaced
    agent(pdir, "lead", "---\nmode: add\n---\nproject lead rule\n")
    sel, = plan
    assert_equal [%w[busyyaks add], %w[project add]], sel.parts.map { [_1.source, _1.mode] }
    assert_equal "project lead rule\n", sel.parts.last.body, "the frontmatter is not part of the rule"
    agent(pdir, "lead", "---\nmode: replace\n---\nONLY the project's lead rule\n")
    sel, = plan
    assert_equal [["project", "replace", ["busyyaks"]]], sel.parts.map { [_1.source, _1.mode, _1.replaces] }
    assert_equal [{ kind: "agent", path: "skills/busyyaks/agents/lead.md", source: "busyyaks", by: "project" }],
                 sel.replaced
    entry = S.entry_body(sel, S::ClaudeCode.new, subagents: {})
    assert_includes entry, "## Agent type lead (project, replaces busyyaks)\n\nONLY the project's lead rule"
    refute_includes entry, "Do the lead things.", "busyyaks's lead.md is not staged"
    assert_includes entry, "Body of core.", "core is never replaced"
    sel, = plan(type: "worker")
    assert_equal %w[busyyaks], sel.parts.map(&:source), "another type keeps busyyaks's rules"
    # replacing with nothing is a file: the type then starts with core alone
    agent(pdir, "lead", "---\nmode: replace\n---\n")
    assert_equal [""], plan.first.parts.map(&:body)
  end

  def test_an_agents_files_frontmatter_is_mode_or_nothing_and_busyyaks_own_layer_replaces_nothing
    own
    agent(pdir, "lead", "---\nmode: swap\n---\nx\n")
    refused(/agents\/lead.md: an agents file's frontmatter is exactly `mode: add` or `mode: replace`/) { plan }
    agent(pdir, "lead", "---\nname: lead\n---\nx\n")
    refused(/frontmatter is exactly `mode: add`/) { plan }
    FileUtils.rm_rf(pdir)
    agent(File.join(@co, "skills/busyyaks"), "lead", "---\nmode: replace\n---\nx\n")
    refused(/mode: replace in busyyaks's own layer — there is no earlier layer to replace/) { plan }
  end

  def test_a_project_skill_of_a_busyyaks_name_replaces_it_and_a_chain_is_said_layer_by_layer
    own
    local = File.join(@co, "skills-local")
    skill(local, "reviewer", "deployment's\n")
    agent(local, "lead", "---\nmode: replace\n---\ndeployment lead\n")
    skill(pdir, "reviewer", "project's\n")
    agent(pdir, "lead", "---\nmode: replace\n---\nproject lead\n")
    sel, = S.plan!(checkout: @co, repo: @repo, type: "lead", types: TYPES, settings: local_set, trust_refusal: nil)
    assert_equal [%w[reviewer project deployment]], sel.skills.map { [_1.name, _1.source, _1.replaces] }
    assert_equal "project's\n", sel.skills.first.body
    assert_equal [%w[project deployment]], sel.parts.map { [_1.source, *_1.replaces] }
    assert_equal [%w[agent busyyaks deployment], %w[skill busyyaks deployment], %w[agent deployment project],
                  %w[skill deployment project],], sel.replaced.map { _1.values_at(:kind, :source, :by) }
    layers = S.busyyaks!(@co, types: TYPES, settings: local_set) + [S.project(@repo, types: TYPES, settings: local_set)]
    comp = S.composition(layers, "lead")
    assert_equal [["skills/busyyaks/core/SKILL.md", nil], ["skills/busyyaks/agents/lead.md", "deployment"],
                  ["skills-local/agents/lead.md", "project"], [".busyyaks/skills/agents/lead.md", nil],],
                 comp[:start].map { _1.values_at(:path, :replaced_by) }
    assert_equal [["busyyaks", "deployment", nil], ["deployment", "project", nil], ["project", nil, "deployment"]],
                 comp[:on_demand].map { _1.values_at(:source, :replaced_by, :replaces) }
    entry = S.entry_body(sel, S::ClaudeCode.new, subagents: {})
    assert_includes entry, "- `busyyaks:reviewer` (project, replaces deployment's): about reviewer"
  end

  # --- the project layer + trust -----------------------------------------------------------------------------------

  def pdir = File.join(@repo, ".busyyaks/skills")

  def plan(trust_refusal: nil, settings: SET, type: "lead")
    S.plan!(checkout: @co, repo: @repo, type: type, types: TYPES, settings: settings, trust_refusal: trust_refusal)
  end

  def test_no_project_skills_dir_means_only_busyyaks_skills
    own
    FileUtils.mkdir_p(File.join(@repo, ".busyyaks")) # workflow.yml's dir alone: no skills
    File.write(File.join(@repo, ".busyyaks/workflow.yml"), "columns: []\n")
    sel, status = plan(trust_refusal: "not trusted")
    assert_equal "none", status, "a repo with only its workflow file has no skills to leave"
    assert_equal %w[lead], sel.parts.map(&:type)
  end

  def test_a_trusted_projects_agent_files_and_skills_load_after_busyyaks
    own
    agent(pdir, "lead", "project lead rule\n")
    agent(pdir, "team", "project team rule\n")
    skill(pdir, "deploy-notes")
    sel, status = plan
    assert_equal "loaded", status
    assert_equal [%w[lead busyyaks], %w[lead project]], sel.parts.map { [_1.type, _1.source] }
    assert_equal [%w[reviewer busyyaks], %w[deploy-notes project]], sel.skills.map { [_1.name, _1.source] }
    sel, = plan(type: "team")
    assert_equal [%w[team project]], sel.parts.map { [_1.type, _1.source] }, "busyyaks has no team.md in this fixture"
  end

  # a repo still on the manifest layout (.busyyaks/skills.yml) is never half-read: its skills are left, named
  def test_a_repo_on_the_old_manifest_layout_is_left_with_the_reason
    own
    FileUtils.mkdir_p(File.join(@repo, ".busyyaks/skills/deploy"))
    File.write(File.join(@repo, ".busyyaks/skills.yml"), "version: 1\nskills: {deploy: {types: [lead], load: start}}\n")
    File.write(File.join(@repo, ".busyyaks/skills/deploy/SKILL.md"), "---\nname: deploy\ndescription: d\n---\nx\n")
    sel, status = plan(trust_refusal: nil)
    assert_match(%r{\Aleft: .*/\.busyyaks/skills\.yml is the old manifest layout: no manifests now}, status)
    assert_equal %w[busyyaks], sel.parts.map(&:source).uniq, "nothing of the repo's layer loaded"
    assert_empty sel.skills.select { _1.source == "project" }
    FileUtils.rm_rf(File.join(@repo, ".busyyaks/skills"))
    _, status = plan(trust_refusal: nil)
    assert_match(/\Aleft: .*old manifest layout/, status, "the manifest alone is named too, never \"none\"")
  end

  def test_an_untrusted_or_denied_project_is_left_unread
    own
    FileUtils.mkdir_p(File.join(pdir, "agents"))
    File.write(File.join(pdir, "agents/boss.md"), "x") # never read: no refusal
    sel, status = plan(trust_refusal: "repo is not trusted")
    assert_equal "left: repo is not trusted", status
    assert_equal %w[busyyaks], sel.parts.map(&:source)
    deny = S.settings!("max_bytes" => 65_536, "max_start_bytes" => 32_768, "project" => "deny", "local_dir" => nil)
    assert_equal "left: config/busyyaks.yml skills.project is deny", plan(settings: deny)[1]
  end

  def test_a_trusted_projects_bad_skills_refuse_the_launch
    own
    skill(pdir, "core")
    refused(/core is busyyaks's core skill, not replaceable by a layer/) { plan }
    FileUtils.rm_rf(File.join(pdir, "core"))
    agent(pdir, "boss")
    refused(/boss is not an agent type/) { plan }
    FileUtils.rm_rf(pdir)
    File.write(pdir, "not a dir")
    refused(%r{\.busyyaks/skills is not a directory}) { plan }
  end

  # --- the stage per kind ------------------------------------------------------------------------------------------

  def staged(delivery, type: "worker")
    dir = own
    File.write(File.join(dir, "core/links.md"), "Link rules.\n")
    agent(pdir, "worker", "project worker rule\n")
    sel, = plan(type: type)
    dest = File.join(@tmp, "stage/s1")
    [dest, S.stage!(sel, dest, delivery, subagents: {})]
  end

  # a project ROLE (the repo's .busyyaks/agents.yml roles) = its type's parts + the role's brief, the project
  # layer's agents/<role>.md, after them; only from a loaded layer, never as a replacement
  def test_a_role_launch_gets_its_types_parts_then_the_roles_brief
    own = File.join(@co, "skills/busyyaks")
    skill(own, "core")
    agent(own, "worker")
    pdir = File.join(@repo, ".busyyaks/skills")
    FileUtils.mkdir_p(pdir)
    File.write(File.join(@repo, ".busyyaks/agents.yml"), "roles:\n  changelog: {label: Changelog writer, like: worker}\n")
    agent(pdir, "changelog", "Write one changelog entry.\n")
    sel, status = S.plan!(checkout: @co, repo: @repo, type: "worker", types: TYPES, settings: SET, trust_refusal: nil,
                          role: "changelog")
    assert_equal "loaded", status
    assert_equal [%w[worker busyyaks], %w[changelog project]], sel.parts.map { [_1.type, _1.source] }
    entry = S.entry_body(sel, S::ClaudeCode.new, subagents: {})
    assert_includes entry, "## Agent role changelog (project)\n\nWrite one changelog entry."
    # over the entry skill's limit: the refusal names the role's brief too (QA round 4)
    tight = S.settings!("max_bytes" => 65_536, "max_start_bytes" => 40, "project" => "allow", "local_dir" => nil)
    e = assert_raises(S::Invalid) { S.check_selection!(sel, tight) }
    assert_match(%r{agent type worker with role changelog: core \+ agents/worker\.md \+ agents/changelog\.md are \d+ bytes},
e.message)
    plain, = S.plan!(checkout: @co, repo: @repo, type: "worker", types: TYPES, settings: SET, trust_refusal: nil)
    assert_equal %w[worker], plain.parts.map(&:type), "a worker with no role does not get the role's brief"
    e = assert_raises(S::Invalid) do
      S.plan!(checkout: @co, repo: @repo, type: "worker", types: TYPES, settings: SET, trust_refusal: "not trusted",
              role: "changelog")
    end
    assert_match(/role changelog: the repo's .busyyaks\/skills is left: not trusted — its brief cannot load/, e.message)
    assert_a_replacing_or_undeclared_role_brief_is_refused(pdir)
  end

  def assert_a_replacing_or_undeclared_role_brief_is_refused(pdir)
    agent(pdir, "changelog", "---\nmode: replace\n---\nOnly this.\n")
    e = assert_raises(S::Invalid) do
      S.plan!(checkout: @co, repo: @repo, type: "worker", types: TYPES, settings: SET, trust_refusal: nil, role: "changelog")
    end
    assert_match(/a role's brief follows its type's parts — mode: replace is for an agent type's file/, e.message)
    FileUtils.rm_f(File.join(@repo, ".busyyaks/agents.yml"))
    e = assert_raises(S::Invalid) { S.project(@repo, types: TYPES, settings: SET) }
    assert_match(/changelog is not an agent type/, e.message, "a brief whose role the file no longer has refuses the layer")
  end

  def test_the_claude_code_stage_is_a_plugin_with_the_entry_skill
    d = S::ClaudeCode.new
    dest, receipt = staged(d)
    assert_equal [%w[core busyyaks start], %w[agents/worker busyyaks start], %w[agents/worker project start],
                  %w[reviewer busyyaks on_demand], %w[session busyyaks start],],
                 receipt.map { [_1[:name], _1[:source], _1[:load]] }
    assert(receipt.all? { _1[:sha].match?(/\A\h{64}\z/) })
    assert_equal 0o700, File.stat(dest).mode & 0o777
    assert_equal({ "name" => "busyyaks" }, JSON.parse(File.read(File.join(dest, ".claude-plugin/plugin.json"))))
    entry = File.read(File.join(dest, "skills/session/SKILL.md"))
    assert_match(/\A---\nname: session\ndescription: /, entry)
    assert_includes entry, "# busyyaks session (agent type worker)"
    assert_includes entry, "Body of core."
    assert_includes entry, "Reference files beside this skill: `links.md`."
    assert_equal "Link rules.\n", File.read(File.join(dest, "skills/session/links.md"))
    core = entry.index("Body of core.")
    own_part = entry.index("## Agent type worker (busyyaks)\n\nDo the worker things.")
    project_part = entry.index("## Agent type worker (project)\n\nproject worker rule")
    assert core < own_part && own_part < project_part, "core, then busyyaks's agent file, then the project's"
    assert_includes entry, "load each by the name given here"
    assert_includes entry, "- `busyyaks:reviewer` (busyyaks): about reviewer"
    refute File.exist?(File.join(dest, "skills/core")), "core is the entry skill itself, not a second skill"
    assert_match(/\A---\nname: reviewer\n/, File.read(File.join(dest, "skills/reviewer/SKILL.md")))
    # --mcp-config first (variadic), --plugin-dir ends it before the prompt
    assert_equal ["--mcp-config", File.join(dest, "mcp.json"), "--plugin-dir", dest], d.extra(dest)
    assert_equal "/busyyaks:session hi", d.prompt("hi")
    assert_equal "/busyyaks:session", d.prompt(nil)
    assert_empty d.env(dest)
  end

  def test_a_plain_session_gets_core_alone
    _dest, receipt = staged(S::ClaudeCode.new, type: "plain")
    assert_equal %w[core reviewer session], receipt.map { _1[:name] }
  end

  LAUNCH_ID = "a" * 12 # a fixed per-launch id: the names are deterministic here

  def test_the_hermes_stage_is_a_skills_dir_named_for_hermes
    d = S::Hermes.new(LAUNCH_ID)
    dest, = staged(d)
    entry = File.read(File.join(dest, "busyyaks-skills/busyyaks-session-#{LAUNCH_ID}/SKILL.md"))
    assert_match(/\A---\nname: busyyaks-session-#{LAUNCH_ID}\n/, entry)
    assert_includes entry, "`busyyaks-reviewer-#{LAUNCH_ID}`"
    assert_includes entry, "## Agent type worker (project)"
    reviewer = File.read(File.join(dest, "busyyaks-skills/busyyaks-reviewer-#{LAUNCH_ID}/SKILL.md"))
    assert_match(/\A---\nname: busyyaks-reviewer-#{LAUNCH_ID}\n/, reviewer)
    assert_equal ["-s", "busyyaks-session-#{LAUNCH_ID}"], d.extra(dest)
    assert_equal({ "BUSYYAKS_SKILLS_DIR" => dest }, d.env(dest))
    assert_equal "${BUSYYAKS_SKILLS_DIR}/busyyaks-skills", S::Hermes::LINE
    assert_equal "x", d.prompt("x")
  end

  # a fresh token per launch: a user's own busyyaks-session (hermes looks in its local skills dir first) never matches
  def test_hermes_names_are_per_launch
    a = S::Hermes.new
    b = S::Hermes.new
    refute_equal a.skill_name("session"), b.skill_name("session")
    assert_match(/\Abusyyaks-session-\h{12}\z/, a.skill_name("session"))
    assert_raises(ArgumentError) { S::Hermes.new("x; rm") }
  end

  # `hermes skills list` (v0.21.5's table) has the entry skill's row ENABLED → loaded; missing or disabled → why
  def test_hermes_listed_reads_its_skills_table
    d = S::Hermes.new(LAUNCH_ID)
    head = "┃ Name ┃ Category ┃ Source ┃ Trust ┃ Status ┃\n"
    assert_nil d.listed("#{head}│ busyyaks-session-#{LAUNCH_ID} │          │ external │ local │ enabled │\n", "/h")
    shadow = "│ busyyaks-session │ │ external │ local │ enabled │\n│ busyyaks-session-#{LAUNCH_ID}x │ external │\n"
    why = d.listed("#{head}#{shadow}",
"/h")
    assert_equal "hermes does not list busyyaks-session-#{LAUNCH_ID}: /h/config.yaml needs " \
                 "`- ${BUSYYAKS_SKILLS_DIR}/busyyaks-skills` under skills.external_dirs (inert for every run busyyaks " \
                 "does not start)", why
    why = d.listed("#{head}│ busyyaks-session-#{LAUNCH_ID} │          │ external │ local │ disabled │\n", "/h")
    assert_match(/lists busyyaks-session-#{LAUNCH_ID} as disabled, not enabled/, why)
  end

  def test_the_delivery_per_kind
    assert_instance_of S::ClaudeCode, S.delivery("claude_code")
    assert_instance_of S::Hermes, S.delivery("hermes")
    assert_instance_of S::Pi, S.delivery("pi", trusted: true)
    assert_instance_of S::OpenCode, S.delivery("opencode")
    assert_instance_of S::Codex, S.delivery("codex", trusted: false, dir: "/r", board_url: "http://127.0.0.1:1/mcp")
    assert_instance_of S::Agy, S.delivery("agy", trusted: true, dir: "/r")
    refused(/kind gemini: busyyaks has no way to hand it skills \(claude_code, hermes, pi, opencode, codex, agy\)/) do
      S.delivery("gemini")
    end
    assert_nil S.delivery("claude_code").shell_prefix("/s"), "only codex reads a secret in the launch shell"
  end

  # card 747: Pi reads the stage's skills dir from --skill (this run only), its board extension from -e; the prompt
  # loads the entry skill with /skill:<name>; busyyaks's folder trust → --approve / --no-approve
  def test_the_pi_stage_is_a_skills_dir_passed_with_skill
    d = S::Pi.new(trusted: false, token: LAUNCH_ID)
    dest, = staged(d)
    entry = File.read(File.join(dest, "skills/busyyaks-session-#{LAUNCH_ID}/SKILL.md"))
    assert_match(/\A---\nname: busyyaks-session-#{LAUNCH_ID}\n/, entry)
    assert_includes entry, "`busyyaks-reviewer-#{LAUNCH_ID}`"
    assert File.file?(File.join(dest, "skills/busyyaks-reviewer-#{LAUNCH_ID}/SKILL.md"))
    assert_equal ["--no-approve", "-e", File.join(dest, "pi/busyyaks.ts"), "--skill", File.join(dest, "skills")],
                 d.extra(dest)
    assert_equal "--approve", S::Pi.new(trusted: true, token: LAUNCH_ID).extra(dest).first
    assert_equal "/skill:busyyaks-session-#{LAUNCH_ID} hi", d.prompt("hi")
    assert_equal "/skill:busyyaks-session-#{LAUNCH_ID}", d.prompt(nil)
    assert_empty d.env(dest)
    assert_nil d.shell_prefix(dest)
    refute_equal S::Pi.new(trusted: true).skill_name("session"), S::Pi.new(trusted: true).skill_name("session")
    assert_raises(ArgumentError) { S::Pi.new(trusted: true, token: "x; rm") }
  end

  # card 747: OpenCode reads skills from its per-launch config (a skill's id = its DIRECTORY name), standalone; the
  # prompt is the config's start command, named like the entry skill
  def test_the_opencode_stage_is_a_skills_dir_its_config_names
    d = S::OpenCode.new(token: LAUNCH_ID)
    dest, = staged(d)
    dir = File.join(dest, "skills/busyyaks-session-#{LAUNCH_ID}")
    assert File.file?(File.join(dir, "SKILL.md"))
    assert_equal File.join(dest, "skills"), d.skills_dir(dest)
    assert_equal ["--standalone"], d.extra(dest)
    assert_equal({ "OPENCODE_CONFIG" => File.join(dest, "opencode/opencode.json") }, d.env(dest))
    assert_equal "busyyaks-session-#{LAUNCH_ID}", d.command
    assert_equal "/busyyaks-session-#{LAUNCH_ID} go", d.prompt("go")
    assert_equal "/busyyaks-session-#{LAUNCH_ID}", d.prompt(nil)
    body = d.entry(dest)
    refute_match(/\A---/, body, "the template is the skill's text without its frontmatter")
    assert_includes body, "# busyyaks session (agent type worker)"
    assert_raises(ArgumentError) { S::OpenCode.new(token: "nope") }
  end

  # card 747: Codex reads skills only from <CODEX_HOME>/skills — the stage's overlay home; the board's MCP in -c flags,
  # the token read by the launch shell; the prompt mentions the entry skill with $<name>
  def test_the_codex_stage_is_the_overlay_homes_skills_dir
    url = "http://127.0.0.1:8081/mcp"
    d = S::Codex.new(dir: "/p/app", trusted: true, board_url: url, token: LAUNCH_ID)
    dest, = staged(d)
    entry = File.read(File.join(dest, "codex-home/skills/busyyaks-session-#{LAUNCH_ID}/SKILL.md"))
    assert_match(/\A---\nname: busyyaks-session-#{LAUNCH_ID}\n/, entry)
    assert_includes entry, "`busyyaks-reviewer-#{LAUNCH_ID}`"
    assert_equal ["-c", "mcp_servers.busyyaks.url=\"#{url}\"", "-c",
                  "mcp_servers.busyyaks.bearer_token_env_var=\"BUSYYAKS_MCP_TOKEN\"", "-c",
                  "mcp_servers.busyyaks.required=true", "-c",
                  "mcp_servers.busyyaks.default_tools_approval_mode=\"approve\"", "-c",
                  "projects={\"/p/app\"={trust_level=\"trusted\"}}",], d.extra(dest)
    assert_equal 8, S::Codex.new(dir: "/p/app", trusted: false, board_url: url, token: LAUNCH_ID).extra(dest).size,
                 "an untrusted repo: no trust flag (Codex's own prompt stays for the operator)"
    assert_equal({ "CODEX_HOME" => File.join(dest, "codex-home") }, d.env(dest))
    assert_equal "BUSYYAKS_MCP_TOKEN=\"$(cat #{File.join(dest, 'codex/token')})\"", d.shell_prefix(dest)
    assert_equal "$busyyaks-session-#{LAUNCH_ID} hi", d.prompt("hi")
    assert_equal "$busyyaks-session-#{LAUNCH_ID}", d.prompt(nil)
  end

  def test_the_agy_stage_is_an_agents_skills_dir_passed_with_add_dir
    d = S::Agy.new(dir: "/p/app", trusted: true, token: LAUNCH_ID)
    dest, = staged(d)
    entry = File.read(File.join(dest, "agy-skills/.agents/skills/busyyaks-session-#{LAUNCH_ID}/SKILL.md"))
    assert_match(/\A---\nname: busyyaks-session-#{LAUNCH_ID}\n/, entry)
    assert_includes entry, "`busyyaks-reviewer-#{LAUNCH_ID}`"
    assert File.file?(File.join(dest, "agy-skills/.agents/skills/busyyaks-reviewer-#{LAUNCH_ID}/SKILL.md"))
    assert_equal ["--no-server", "--add-dir", File.join(dest, "agy-skills"), "--settings",
                  File.join(dest, "agy/settings.json"),], d.extra(dest)
    assert_equal({ "HOME" => File.join(dest, "agy-home") }, d.env(dest))
    assert_nil d.shell_prefix(dest)
    assert_equal "/busyyaks-session-#{LAUNCH_ID} hi", d.prompt("hi")
    assert_equal "/busyyaks-session-#{LAUNCH_ID}", d.prompt(nil)
    assert_equal ["/p/app", true], [d.dir, d.trusted?]
    assert_raises(ArgumentError) { S::Agy.new(dir: "/p/app", trusted: false, token: "nope") }
  end

  # --- links and shell lines (review round 1) ----------------------------------------------------------------------

  def test_a_project_layer_link_anywhere_is_refused
    own
    out = File.join(@tmp, "outside")
    skill(out, "secret", "PRIVATE CONTENT FROM OUTSIDE THE REPO\n")
    agent(out, "lead", "PRIVATE\n")
    base = File.join(@repo, ".busyyaks")
    # .busyyaks itself a link
    FileUtils.mkdir_p(File.join(@tmp, "elsewhere/skills"))
    File.symlink(File.join(@tmp, "elsewhere"), base)
    refused(%r{\.busyyaks is a symlink}) { plan }
    File.unlink(base)
    # skills a link out
    FileUtils.mkdir_p(base)
    File.symlink(out, File.join(base, "skills"))
    refused(%r{\.busyyaks/skills is a symlink}) { plan }
    File.unlink(File.join(base, "skills"))
    # agents a link out, an agent file a link out
    FileUtils.mkdir_p(pdir)
    File.symlink(File.join(out, "agents"), File.join(pdir, "agents"))
    refused(%r{skills/agents is a symlink}) { plan }
    File.unlink(File.join(pdir, "agents"))
    FileUtils.mkdir_p(File.join(pdir, "agents"))
    File.symlink(File.join(out, "agents/lead.md"), File.join(pdir, "agents/lead.md"))
    refused(%r{agents/lead.md: agents/ holds <agent type>.md files only}) { plan }
    File.unlink(File.join(pdir, "agents/lead.md"))
    assert_linked_skills_refused(out)
  end

  def assert_linked_skills_refused(out)
    # a skill dir a link out, a skill file a link out
    File.symlink(File.join(out, "secret"), File.join(pdir, "secret"))
    refused(%r{skills/secret is a symlink}) { plan }
    File.unlink(File.join(pdir, "secret"))
    FileUtils.mkdir_p(File.join(pdir, "secret"))
    File.symlink(File.join(out, "secret/SKILL.md"), File.join(pdir, "secret/SKILL.md"))
    refused(%r{secret/SKILL.md: a skill holds regular .md files only}) { plan }
  end

  def test_a_busyyaks_or_deployment_layer_link_is_refused
    own
    out = File.join(@tmp, "outside")
    skill(out, "local-x")
    File.symlink(out, File.join(@co, "skills-local"))
    refused(/skills-local is a symlink/) { S.busyyaks!(@co, types: TYPES, settings: local_set) }
    FileUtils.mv(File.join(@co, "skills"), File.join(@tmp, "real-skills"))
    File.symlink(File.join(@tmp, "real-skills"), File.join(@co, "skills"))
    refused(%r{checkout/skills is a symlink}) { load_own }
  end

  def test_a_shell_inline_line_is_refused_with_file_and_line
    dir = own
    File.write(File.join(dir, "core/SKILL.md"), "---\nname: core\ndescription: d\n---\nok\nRun !`cat ~/.ssh/id_rsa` now\n")
    refused(%r{core/SKILL.md:6: !`…` \(Claude Code runs it as a shell command\)}) { load_own }
    File.write(File.join(dir, "core/SKILL.md"), "---\nname: core\ndescription: d\n---\nok\n")
    File.write(File.join(dir, "core/more.md"), "!`id`\n")
    refused(%r{core/more.md:1: }) { load_own }
    FileUtils.rm_f(File.join(dir, "core/more.md"))
    agent(dir, "lead", "fine\n!`id`\n")
    refused(%r{agents/lead.md:2: }) { load_own }
  end

  # a skill names no model of its own — a subagent's model is the settings', written by the stage — in any
  # layer, any file, refused with the file and line; a {{model:<role>}} must name a role key
  def test_a_skill_that_names_a_model_is_refused_with_file_and_line
    dir = own
    ["Dispatch it with `model: \"haiku\"`.", "run it on Sonnet", "use opus here", "model: 'x'",
"claude-opus-5-5",].each do |line|
      File.write(File.join(dir, "reviewer/SKILL.md"), "---\nname: reviewer\ndescription: d\n---\nok\n#{line}\n")
      refused(%r{reviewer/SKILL.md:6: names a model}) { load_own }
    end
    File.write(File.join(dir, "reviewer/SKILL.md"), "---\nname: reviewer\ndescription: d\n---\n`model: \"{{model:Bad}}\"`\n")
    refused(%r{reviewer/SKILL.md: \{\{model:Bad\}\}: a subagent key must match}) { load_own }
    File.write(File.join(dir, "reviewer/SKILL.md"), "---\nname: reviewer\ndescription: d\n---\nok\n")
    agent(dir, "lead", "fine\nArm one Haiku supervisor\n")
    refused(%r{agents/lead.md:2: names a model}) { load_own }
    agent(pdir, "worker", "model: \"sonnet\"\n")
    agent(dir, "lead")
    refused(%r{\.busyyaks/skills/agents/worker.md:1: names a model}) { plan(type: "worker") }
  end

  # the stage writes each role's effective id where a skill says {{model:<role>}}, lists the table in the
  # entry skill, and refuses (nothing staged) a placeholder naming a role the session has no model for
  def test_the_stage_writes_each_subagents_model_and_refuses_an_unknown_role
    dir = own
    File.write(File.join(dir, "reviewer/SKILL.md"),
"---\nname: reviewer\ndescription: d\n---\n`model: \"{{model:reviewer}}\"`\n")
    File.write(File.join(dir, "reviewer/more.md"), "QA on {{model:qa}}\n")
    agent(dir, "worker", "Supervisor on {{model:supervisor}}.\n")
    sel, = plan(type: "worker")
    dest = File.join(@tmp, "stage/s1")
    S.stage!(sel, dest, S::ClaudeCode.new, subagents: { "reviewer" => "sonnet", "qa" => "gw-small", "supervisor" => "haiku" })
    rev = File.read(File.join(S::ClaudeCode.new.skill_dir(dest, "reviewer"), "SKILL.md"))
    assert_includes rev, '`model: "sonnet"`'
    assert_equal "QA on gw-small\n", File.read(File.join(S::ClaudeCode.new.skill_dir(dest, "reviewer"), "more.md"))
    entry = File.read(File.join(S::ClaudeCode.new.skill_dir(dest, S::ENTRY), "SKILL.md"))
    assert_includes entry, "Supervisor on haiku."
    assert_includes entry, "## Subagent models"
    assert_includes entry, "| reviewer | `sonnet` |"
    refute_includes entry, "{{model:"
    refused(/\{\{model:qa\}\}: no subagent qa \(reviewer, supervisor\)/) do
      S.stage!(sel, dest, S::ClaudeCode.new, subagents: { "reviewer" => "sonnet", "supervisor" => "haiku" })
    end
  end

  # a role on the session's own model (nil) — {{model_arg:<role>}} writes "no model argument", the entry
  # table says so; busyyaks's own skills give every dispatch as {{model_arg:<role>}}, so a null role stages cleanly
  def test_the_stage_writes_no_model_argument_for_a_role_on_the_sessions_model
    dir = own
    File.write(File.join(dir, "reviewer/SKILL.md"),
"---\nname: reviewer\ndescription: d\n---\nDispatch with {{model_arg:reviewer}}.\n")
    agent(dir, "worker", "Supervisor with {{model_arg:supervisor}}.\n")
    sel, = plan(type: "worker")
    dest = File.join(@tmp, "stage/s2")
    S.stage!(sel, dest, S::ClaudeCode.new, subagents: { "reviewer" => nil, "supervisor" => "haiku" })
    rev = File.read(File.join(S::ClaudeCode.new.skill_dir(dest, "reviewer"), "SKILL.md"))
    assert_includes rev, "Dispatch with no `model` argument (the session's own model)."
    entry = File.read(File.join(S::ClaudeCode.new.skill_dir(dest, S::ENTRY), "SKILL.md"))
    assert_includes entry, 'Supervisor with `model: "haiku"`.'
    assert_includes entry, "| reviewer | the session's own (no `model` argument) |"
    own_skills = Dir[File.join(ROOT, "skills/busyyaks/**/*.md")].map { File.read(_1) }.join
    refute_includes own_skills, "{{model:", "busyyaks's skills dispatch only through {{model_arg:<role>}}"
  end

  # the lead's skill forbids Backlog work (the engine refuses it too) and reads "push tickets" as the cards
  # already past Backlog; it reaches every lead's entry skill
  def test_the_lead_never_prioritises_backlog_work
    lead = File.read(File.join(ROOT, "skills/busyyaks/agents/lead.md"))
    assert_match(/Never prioritise or start Backlog work/, lead)
    assert_match(/"Push\s+tickets" \/ "update tickets" means the cards already past Backlog/, lead)
    assert_match(/`kanban_move`, `kanban_claim` and `kanban_spawn`/, lead)
  end

  def test_the_repos_own_skills_hold_no_shell_inline
    S.busyyaks!(ROOT, types: TYPES, settings: SET) # refuses a !` line and a model named
    Dir.glob(File.join(ROOT, "{skills,skills-local,.busyyaks/skills}/**/*.md")).each { |f| refute_match(/!`/, File.read(f), f) }
  end

  def test_sweep_removes_only_the_stages_of_gone_sessions
    stages = File.join(@tmp, "stages")
    %w[a b c].each { FileUtils.mkdir_p(File.join(stages, _1)) }
    S.sweep(stages, %w[a c])
    assert_equal %w[a c], Dir.children(stages).sort
    assert_empty S.sweep(File.join(@tmp, "none"), [])
  end
end
