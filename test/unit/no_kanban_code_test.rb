# frozen_string_literal: true

require "test_helper"

# busyyaks keeps NO kanban logic of its own: the engine, the operator API handlers, the MCP tool definitions, the
# notifier / watchdog and the React board all come from the vendored agents_kanban (vendor/agents_kanban,
# frontend/src/vendor/agents_kanban) and everything that is busyyaks's own is a value in config/kanban.yml.
# This test fails when engine code grows back outside the vendored copies — the pattern list names what moved out
# when the board became one shared library for every host.
class NoKanbanCodeTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  # [glob of busyyaks's own code, patterns that only the engine may contain]
  RUBY_GLOBS = %w[
    lib/**/*.rb app/**/*.rb bin/* config/*.rb config/db/migrate/2026111[2-9]*.rb config/db/migrate/202612*.rb
  ].freeze
  # any one pattern matching a line is a hit, so an alternation split over two patterns forbids the same lines
  RUBY_FORBIDDEN = [
    /class (Kanban|KanbanTools|Attachments|AttachmentPolicy|Notifier|CardLinks)\b/,
    /module (SessionDialog|BacklogMd|CardLinks|Rev)\b/,
    /COLUMNS\s*=\s*\{/, /OPERATOR_ONLY\s*=/,
    /def (enqueue_ping|watch_owners|dialog_question|handoff|relay_undelivered)\b/,
    /def (agent_move!|register_session|launch_check!|expire_dialogs|sessions_sync)\b/,
    /max_sessions\s*[<>]=?/,
    /def self\.card_json/, /:card_pings\]|:session_dialogs\]|:checklist_items\]|:board_labels\]/, /db\[:cards\]/,
    /"kanban_handoff"|"kanban_ask"|name: "kanban_/, /"human_check"|"human_input"|"ready_merge"/,
  ].freeze
  # lib/busyyaks/kanban.rb is the one adapter allowed to name columns (the Backlog.md status map it hands the engine);
  # bin/daily-report is a prose prompt for the report model, not code
  RUBY_SKIP = %w[/vendor/ lib/busyyaks/kanban.rb bin/daily-report].freeze
  JS_GLOBS = %w[frontend/src/**/*.ts frontend/src/**/*.tsx frontend/src/**/*.css].freeze
  JS_FORBIDDEN = [
    /export function (Board|CardDialog|MarkdownEditor|CardItem|ChecklistView|LabelsPanel|OwnerPanel)\b/,
    /function (dropPosition|applyTool|dueState|splitCard|noListener|pingLine)\b/,
    /className=.kb-(card|col|list|dialog|question|handoff)/, /\.kb-(card|col|list|dialog|question|handoff|lchip|strip)\b/,
    /"human_check"|"human_input"/,
  ].freeze

  def files(globs, skip)
    globs.flat_map { |g| Dir.glob(File.join(ROOT, g)) }
         .reject { |f| Array(skip).any? { |s| f.include?(s) } || File.directory?(f) }
  end

  def offenders(globs, patterns, skip)
    files(globs, skip).flat_map do |f|
      File.read(f, encoding: "UTF-8").each_line.with_index(1).filter_map do |line, n|
        next if line.lstrip.start_with?("#", "//", "*", "/*") # a comment may name the old world

        hit = patterns.find { |re| line.match?(re) }
        hit && "#{f.delete_prefix("#{ROOT}/")}:#{n}: #{line.strip[0, 90]}"
      end
    end
  end

  def test_no_engine_code_outside_the_vendored_ruby_port
    hits = offenders(RUBY_GLOBS, RUBY_FORBIDDEN, RUBY_SKIP)
    assert_empty hits, "kanban logic outside vendor/agents_kanban:\n#{hits.join("\n")}"
  end

  def test_no_board_code_outside_the_vendored_react_port
    hits = offenders(JS_GLOBS, JS_FORBIDDEN, "/vendor/")
    assert_empty hits, "board code outside frontend/src/vendor/agents_kanban:\n#{hits.join("\n")}"
  end

  def test_the_board_config_is_the_coding_fixture_plus_busyyaks_values
    cfg = Busyyaks::Kanban.config.to_h
    fixture = JSON.parse(File.read(File.join(ROOT, "vendor/agents_kanban/fixtures/boards/coding.json")))
    # launchers, agent types, the cap and the dialog timings are busyyaks's own (its prompts, its caps), pinned below,
    # not the fixture's; the system author is the fixture's (both sign as busyyaks)
    own = %w[theme launchers agent_types concurrency session_dialogs]
    assert_equal fixture.except(*own), cfg.except(*own), "config/kanban.yml drifted from the engine's coding host config"
    assert_equal "busyyaks", cfg["system_author"], "the engine's own activity and pings are signed busyyaks"
    assert_equal({ "settle_seconds" => 30, "context_minutes" => 10 }, cfg["session_dialogs"],
                 "a dialog is asked once on screen 30 s and quotes the agent's last 10 min")
    assert_equal %w[fullclaude localclaude], cfg["launchers"].map { |l| l["key"] }, "the commands are the board config's"
    assert_equal %w[lead worker team plain], cfg["agent_types"].map { |t| t["key"] }, "the Launch bar's types"
    assert_equal [true, true, true, false], cfg["agent_types"].map { |t| !t["prompt"].nil? },
                 "Launch / Sub team = a prompt, Plain = none"
    assert_equal [%w[queued working review gate], [], [], []], cfg["agent_types"].map { |t| t["takes"] },
                 "lead-first: an ownerless card in any work column or a gate is the lead's; it starts the " \
                 "worker (kanban_spawn)"
    assert_equal [1, 0, 0, 0], cfg["agent_types"].map { |t| t["max_per_project"] },
                 "one lead per board; nothing else capped"
    assert_equal [0, 0, 0, 0], cfg["agent_types"].map { |t| t["max"] }
    assert_equal 0, cfg["concurrency"]["max_sessions"], "0 = no cap"
    assert_every_type_runs_a_model_of_its_harness(cfg)
    # a worker / sub team runs only under the board's running lead, on its launcher (localclaude lead → localclaude
    # sessions); nothing picks a launcher (no spawn_launcher)
    assert_equal [nil, "lead", "lead", nil], cfg["agent_types"].map { |t| t["under"] }
    assert_equal [%w[fullclaude localclaude]] * 4, cfg["agent_types"].map { |t| t["launchers"] }
    assert(cfg["agent_types"].none? { |t| t.key?("spawn_launcher") || t.key?("spawns_for") })
    assert_equal "", cfg["table_prefix"], "busyyaks's tables keep their names"
    refute_empty cfg["theme"]
  end

  def assert_every_type_runs_a_model_of_its_harness(cfg)
    assert_equal ["localclaude"], cfg["launchers"].select { |l| l["via_shell"] }.map { |l| l["key"] }
    # model per harness: every type has a model on every launcher it runs, one its harness lists — under
    # the gateway launcher the gateway's own ids, so a --model there names what the gateway serves
    # (the ids a harness runs are busyyaks's key: the revision's, never the engine's config)
    runs = Busyyaks::AgentModels.harnesses(Busyyaks::AgentSettings.current(Busyyaks::Kanban.db)[:doc])
    assert_equal [{ "fullclaude" => "opus", "localclaude" => "gw-large" }] * 2 +
                 [{ "fullclaude" => "sonnet", "localclaude" => "gw-small" }] * 2,
                 cfg["agent_types"].map { |t| t["model"] }, "the model each type starts with"
    cfg["agent_types"].each do |t|
      t["model"].each { |h, id| assert_includes runs.fetch(h), id, "#{t['key']} on #{h}: a model its harness runs" }
    end
  end

  # config/kanban.example.yml is what a stranger copies (README Quickstart) and config/agents.template.yml the agent
  # settings a fresh database starts with: together they load on the vendored engine and carry nothing of
  # one operator's box or workflow — one plain `claude` launcher in Claude Code's default permission mode, Claude Code's
  # own model aliases (no model id of one account), prompts that name no column (an agent reads a card's transitions
  # from kanban_card).
  def test_the_example_config_loads_and_is_generic
    path = File.join(ROOT, "config/kanban.example.yml")
    ex = Busyyaks::AgentSettings.host(Busyyaks::AgentSettings.file_hash(path), Busyyaks::AgentSettings.template)
    assert_equal [["claude", "claude", [], false]], ex.launchers.map { |l| [l.key, l.command, l.args, l.via_shell] }
    assert_equal %w[lead worker team], ex.agent_type_keys
    # model per harness: Claude Code's own aliases — opus for the lead and the worker, sonnet for the rest
    assert_equal %w[opus opus sonnet], ex.agent_types.map { |t| t.model_for("claude") }, "Claude Code's aliases only"
    assert_equal %w[claude] * 3, ex.agent_types.map { |t| t.launcher!(nil) }, "one launcher = unambiguous"
    # a repo without CI must work: no CI URL demanded at handoff (a commented option); green CI at a gate is the board's
    # own setting (requires_green_ci), never this file's
    refute ex.handoff.requires_ci_url
    refute_respond_to ex, :approval
    assert_nil ex.review_loop, "no review-loop columns of one operator's board (a commented option)"
    uncommented = [path, Busyyaks::AgentSettings::TEMPLATE].map do |f|
      File.readlines(f).reject { |l| l.lstrip.start_with?("#") }.join
    end.join
    forbidden = /bypassPermissions|localclaude|fullclaude|claude-[a-z]+-\d|Local:|local board|Deployed locally|
                 jenkins|qa-cookie|https?:\/\/|Ready to merge|Human Check|In progress|local_(?:agent|author|human|merged)|
                 Awaiting merge|Human input/xi
    assert_nil uncommented[forbidden], "operator-specific text in the example: #{uncommented[forbidden].inspect}"
    ex.agent_types.filter_map(&:prompt).each { |pr| refute_match(/\bTo do\b|Review PR|Merged/, pr) }
    assert_match(/transitions/, ex.agent_type("worker").prompt, "the worker reads where a card may go from kanban_card")
  end

  # The pin is git's content id of each vendored path (tree / blob ids: identical in the public engine repo and its
  # private local repo, whose commit shas differ), one table rendered into both VENDOR.md files by
  # scripts/vendor-kanban-engine.sh.
  def test_the_vendored_copies_carry_one_pin_table
    paths = %w[ruby fixtures react/src SPEC.md config.example.yml LICENSE]
    pins = %w[vendor/agents_kanban/VENDOR.md frontend/src/vendor/VENDOR.md].map do |f|
      File.read(File.join(ROOT, f)).scan(/^\| `([^`]+)` \| `(\h{40})` \|$/).to_h
    end
    assert_equal paths, pins.first.keys, "pin rows of vendor/agents_kanban/VENDOR.md"
    assert_equal pins.first, pins.last, "the ruby and react halves carry different pins"
  end

  def test_the_vendored_copies_name_the_public_engine_repo
    %w[vendor/agents_kanban/VENDOR.md frontend/src/vendor/VENDOR.md scripts/vendor-kanban-engine.sh].each do |f|
      text = File.read(File.join(ROOT, f))
      assert_includes text, "robertziel/busyyaks_agents_kanban_module", f
      refute_includes text, "busyyaks_kanban_engine", "#{f} names the old engine repo"
    end
  end
end
