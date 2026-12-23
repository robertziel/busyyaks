# frozen_string_literal: true

require "test_helper"
require "sequel"
require "tmpdir"
require "json"

Sequel.extension :migration

# The agents_kanban host migrations replay on a FRESH database step by step (each pinned to the engine schema step it
# introduced), and 20261116000000 (the boards) rolls back to the v5 shape main's code expects: `workflows` with every
# edited board's transitions — unless a board's columns changed, which v5 cannot hold: then the rollback refuses.
class MigrationsTest < Minitest::Test
  DIR = File.expand_path("../../config/db/migrate", __dir__)
  BOARDS = 20_261_116_000_000
  WORKFLOWS = 20_261_115_000_000
  BEFORE_V3 = 20_261_121_000_000 # the last migration before workflow v3 (whose down refuses: the rollback tests stop here)
  V3 = 20_261_122_000_000
  V3_FLAGS = 20_261_123_000_000 # the last migration before the v9 graph-position drop
  V9 = 20_261_124_000_000 # the last migration before v10 (gate head / state)
  BEFORE_LOCAL = 20_261_125_000_000 # the last migration before the local naming
  LOCAL = 20_261_130_000_000
  BEFORE_PRS = 20_261_202_000_000 # the last migration before the assigned PRs
  BEFORE_SESSION_BOARDS = 20_261_205_000_000 # the last migration before v11 (session boards: boards.archived_at)
  BEFORE_LEAD_FIRST = 20_261_206_000_000 # the last migration before v12 (lead-first boards)
  BEFORE_PR_LISTS = 20_261_209_492_000 # the last migration before v14 (a card's PRs are a list)
  BEFORE_PR_FLAGS = 20_261_208_467_999 # just before the PR base / merge flags: whatever lands before it stays
  BEFORE_AURORA = 20_261_231_762_999 # just before Aurora became the default Appearance
  BEFORE_DENSITY = 20_261_232_062_999 # just before an Appearance revision carries `density`
  BEFORE_DETACHED = 20_261_224_280_999 # just before projects.detached_sha
  BEFORE_PROGRESS = 20_261_209_491_999 # just before the progress watch (Schema v13 + projects.branch_tips)
  RUNTIME = 20_261_217_523_000 # the runtime settings (before writer_sync_seconds joined them)
  BEFORE_HOLD = 20_261_217_523_000 # the last migration before v15 (On hold)
  BEFORE_GREEN_CI = 20_261_221_574_000 # the last migration before v16 (green CI per gate)
  BEFORE_BY_PREFIX = 20_261_221_584_000 # the last migration before the by_ session names
  BEFORE_TEAM_LEAD = 20_261_224_600_000 # the last migration before the lead's label became its name
  BEFORE_LAUNCH_BAR = 20_261_225_000_000 # the last migration before the Launch bar's keys (launchable, launch_label)
  BEFORE_LEAD_UNASSIGNABLE = 20_261_225_100_000 # the last migration before v17 (card 612: a lead is never an assignee)
  BEFORE_COMMENT_ACTIONS = 20_261_225_612_000 # the last migration before v18 (comment actions)
  BEFORE_PARKED = 20_261_225_613_000 # the last migration before v19 (parked exits are the operator's)
  BEFORE_GATEWAY_CONTEXT = 20_261_231_752_100 # the last migration before the daily report's context from the gateway
  BEFORE_AGENT_MODELS = 20_261_229_675_000 # the last migration before the models per harness
  BEFORE_IMPLEMENT = 20_261_231_798_000 # the last migration before the implement subagent role
  BEFORE_BASE_URL = 20_261_231_815_000 # the last migration before git_host_connections.base_url
  BEFORE_ACKNOWLEDGE = 20_261_231_830_000 # the last migration before v22 (Acknowledge; v21 = sub-boards)

  IMPLEMENT = 20_261_231_815_000 # the implement subagent role (card 815): the step before the MCP call log
  # The scratch database is of the suite's adapter (DATABASE_ADAPTER): a SQLite file, or a PostgreSQL database
  # <POSTGRES_DB>_mig created on the same server (the CI role has CREATEDB) and dropped after each test.
  def setup
    # ROM::SQL.migration (the migration files' DSL) needs the app's gateway booted; the migrations run on a scratch DB below
    Hanami.app["db.gateway"]
    @dir = Dir.mktmpdir("mig")
    @setup = Busyyaks::Database.from_env
    @db = @setup.adapter == "sqlite" ? Sequel.connect("sqlite://#{File.join(@dir, 'm.sqlite3')}") : scratch_postgres
  end

  def teardown
    @db.disconnect
    FileUtils.rm_rf(@dir)
    admin { |a| a.run("DROP DATABASE IF EXISTS #{a.literal(Sequel.identifier(@scratch))}") } if @scratch
  end

  def admin(&) = Sequel.connect(@setup.url, **@setup.options, &)

  def scratch_postgres
    @scratch = "#{@setup.options.fetch(:database)}_mig"
    admin do |a|
      id = a.literal(Sequel.identifier(@scratch))
      a.run("DROP DATABASE IF EXISTS #{id}")
      a.run("CREATE DATABASE #{id}")
    end
    Sequel.connect(@setup.url, **@setup.options, database: @scratch)
  end

  # Sequel's migrator `load`s every migration file again on each run, and a reloaded file's coverage restarts from
  # zero: the measured lines would be only those of this process's LAST migrate call, which depends on
  # minitest's random test order. Each file is loaded once per process instead; the migration objects are stateless
  # (`apply(db, direction)`), so every run behaves as with a fresh load.
  class OnceMigrator < Sequel::TimestampMigrator
    LOADED = {}
    private_constant :LOADED

    def load_migration_file(file) = LOADED[file] ||= super
  end

  # the migration files use ROM's DSL (ROM::SQL.migration), which needs a current gateway: the app's, while the
  # migrations themselves run on the scratch database
  def migrate(target = nil)
    capture_io { ROM::SQL.with_gateway(Hanami.app["db.gateway"]) { OnceMigrator.new(@db, DIR, target: target).run } }
  end
  def applied = @db[:schema_migrations].select_map(:filename).map { |f| f.to_i }
  def coding = JSON.parse(File.read(File.expand_path("../../vendor/agents_kanban/fixtures/boards/coding.board.json", __dir__)))

  def store
    host = Busyyaks::AgentSettings.migration_host(Busyyaks::Kanban::CONFIG_PATH)
    AgentsKanban::Store.new(@db, config: host, markdown: Busyyaks::Kanban.markdown,
                                 boards: ->(s) { @db[:projects].where(slug: s).any? },
                                 ci: Busyyaks::Kanban.ci_port(@db, interval: 60), # runtime_settings may not exist yet
                                 prs: Busyyaks::Kanban.pr_roles(@db))
  end

  # A board edit on a schema BEFORE v21: the store's board_save also asks cards.split_from (sub-boards), a column
  # these rollback tests' schema does not have yet, so the edit goes through the board rows' own repository.
  def save_board(slug, shape)
    host = Busyyaks::AgentSettings.migration_host(Busyyaks::Kanban::CONFIG_PATH)
    AgentsKanban::BoardRepo.new(@db, tables: AgentsKanban::Schema.tables(host.table_prefix), host: host,
                                     known: ->(s) { @db[:projects].where(slug: s).any? })
                           .save(slug, shape, by: "op", cards_in: ->(*) { {} })
  end

  def project(slug)
    @db[:projects].insert(slug: slug, path: "/nonexistent/#{slug}", branch: "main", own: true, last_commit_at: 1,
                          commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
  end

  # a board's transitions as [name, from, to, by]
  def transitions_of(slug)
    @db[:board_transitions].where(project_slug: slug).select_map(%i[name from_keys to_key by])
                           .map { |n, f, t, b| [n, JSON.parse(f), t, b] }
  end

  def test_a_fresh_database_replays_every_step_and_v5_has_the_workflows_table_before_v6_replaces_it
    migrate(WORKFLOWS)
    assert @db.table_exists?(:workflows), "the v5 step still creates its table on a fresh DB"
    refute @db.table_exists?(:boards)
    assert_equal %i[id project_slug body updated_by updated_at], @db.schema(:workflows).map(&:first)
    project("g/r")
    strict = [{ "name" => "Start work", "from" => "todo", "to" => "doing", "by" => "any" },
              { "name" => "Approve", "from" => "human_check", "to" => "ready", "by" => "operator" },]
    body = JSON.generate("name" => "strict", "transitions" => strict)
    @db[:workflows].insert(project_slug: "g/r", body: body, updated_by: "op", updated_at: 7)
    migrate
    assert_includes applied, BOARDS
    refute @db.table_exists?(:workflows), "carried over and dropped"
    assert_equal ["", "g/r"], @db[:boards].order(:project_slug).select_map(:project_slug)
    assert_equal [["Start work", "todo", "doing", "any"], ["Approve", "human_check", "ready", "operator"]],
                 transitions_of("g/r")
    assert_equal coding["transitions"].size, @db[:board_transitions].where(project_slug: "").count
  end

  def test_rollback_restores_workflows_from_the_edited_boards_and_a_second_migrate_rebuilds_them
    migrate(BEFORE_V3)
    %w[g/r p same].each { |s| project(s) }
    st = store
    shape = coding
    save_board("g/r", shape.merge("transitions" => [{ "name" => "Go", "from" => "todo", "to" => "doing", "by" => "agent" },
                                                    { "name" => "Approve", "from" => "human_check", "to" => "ready",
                                                      "by" => "operator", },]))
    st.board_of("same") # the template's copy, unchanged: no workflows row on rollback (main's "no row = default")
    migrate(WORKFLOWS)
    refute_includes applied, BOARDS
    refute @db.table_exists?(:boards)
    assert @db.table_exists?(:workflows)
    rows = @db[:workflows].all
    assert_equal ["g/r"], rows.map { |r| r[:project_slug] }
    assert_equal [{ "name" => "Go", "from" => "todo", "to" => "doing", "by" => "agent" },
                  { "name" => "Approve", "from" => "human_check", "to" => "ready", "by" => "operator" },],
                 JSON.parse(rows.first[:body])["transitions"]
    assert_equal "op", rows.first[:updated_by]
    migrate(BEFORE_V3)
    assert_equal [%w[Go todo doing agent], %w[Approve human_check ready operator]], transitions_of("g/r")
    assert_equal coding["transitions"].size, @db[:board_transitions].where(project_slug: "p").count
  end

  def test_rollback_refuses_when_a_boards_columns_changed
    migrate(BEFORE_V3)
    project("g/r")
    shape = coding
    staging = { "key" => "staging", "label" => "Staging", "type" => "review" }
    save_board("g/r", shape.merge("columns" => shape["columns"] + [staging]))
    e = assert_raises(Sequel::Error) { migrate(WORKFLOWS) }
    assert_match(%r{irreversible: the boards of g/r have columns the template has not.*restore the pre-migration backup},
                 e.message)
    assert @db.table_exists?(:boards), "nothing dropped"
    assert_includes applied, BOARDS
  end
  # v7 adds board_columns.hide_after_hours. A board that sets no value folds each column by its type's
  # default (done 24 h, parked 168 h, the rest 72 h). A board's own value overrides the default and survives a
  # reload; other boards keep the defaults.
  def test_v7_hide_after_hours_defaults_by_type_and_a_board_keeps_its_own_values
    migrate
    assert_includes @db.schema(:board_columns).map(&:first), :hide_after_hours
    %w[g/r p].each { |s| project(s) }
    st = store
    defaults = { "backlog" => 168, "todo" => 72, "doing" => 72, "qa" => 72, "human_check" => 72, "ready" => 72, "merged" => 24 }
    assert_equal defaults, st.board_of("p").hide_after_hours
    shape = coding
    own = { "merged" => 6, "human_check" => 0 }
    columns = shape["columns"].map { |c| own.key?(c["key"]) ? c.merge("hide_after_hours" => own[c["key"]]) : c }
    tuned = shape.merge("columns" => columns)
    st.board_save("g/r", tuned, by: "op")
    assert_equal defaults.merge("merged" => 6, "human_check" => 0), store.board_of("g/r").hide_after_hours
    assert_equal [6, 0], @db[:board_columns].where(project_slug: "g/r", key: %w[merged human_check]).order(:key)
                                            .select_map(:hide_after_hours).reverse
    assert_equal defaults, store.board_of("p").hide_after_hours
  end

  # v9 drops board_columns.x / y (the editor lays the graph out itself); its rollback puts them back, NOT NULL without a
  # default, at the serpentine the v8 code drew from, and up again drops them with the boards intact
  def test_v9_drops_the_graph_positions_and_rolls_back_to_the_v8_shape
    migrate
    project("p")
    before = store.board_of("p")
    assert_empty @db.schema(:board_columns).map(&:first) & %i[x y]
    migrate(V3_FLAGS)
    cols = @db.schema(:board_columns).to_h
    assert_equal [false, false], [cols[:x][:allow_null], cols[:y][:allow_null]]
    assert_equal [nil, nil], [cols[:x][:ruby_default], cols[:y][:ruby_default]]
    assert_equal [[0, 60, 80], [1, 230, 260], [2, 400, 80]],
                 @db[:board_columns].where(project_slug: "p").order(:position).select_map(%i[position x y]).first(3)
    migrate
    assert_empty @db.schema(:board_columns).map(&:first) & %i[x y]
    assert_equal before, store.board_of("p")
  end

  def test_v10_adds_the_gate_head_and_state_and_rolls_back
    migrate
    assert_equal %i[gate_head gate_state], @db.schema(:cards).map(&:first) & %i[gate_head gate_state]
    assert_includes @db.schema(:gh_pr_checks).map(&:first), :head
    migrate(V9)
    assert_empty @db.schema(:cards).map(&:first) & %i[gate_head gate_state]
    refute_includes @db.schema(:gh_pr_checks).map(&:first), :head
    migrate
    assert_includes @db.schema(:gh_pr_checks).map(&:first), :head
  end

  # v11 adds boards.archived_at; its rollback is refused while session boards exist (below v11 a
  # `session:*` row would read as a project's board) and goes once they are removed
  def test_v11_session_boards_roll_back_only_without_session_boards
    migrate
    assert_includes @db.schema(:boards).map(&:first), :archived_at
    st = store
    st.session_board!("s_one", by: "s_one")
    e = assert_raises(StandardError) { migrate(BEFORE_SESSION_BOARDS) }
    assert_match(/rollback refused: 1 session board\(s\) exist \(session:s_one\)/, e.message)
    assert_includes @db.schema(:boards).map(&:first), :archived_at
    %i[board_transitions board_columns boards].each { |t| @db[t].where(project_slug: "session:s_one").delete }
    migrate(BEFORE_SESSION_BOARDS)
    refute_includes @db.schema(:boards).map(&:first), :archived_at
    migrate
    assert_includes @db.schema(:boards).map(&:first), :archived_at
  end

  # the up adds detached_sha and turns a stored "" branch (a detached HEAD read before it) into null; the
  # down drops the column
  def test_detached_sha_clears_blank_branches_and_rolls_back
    migrate(BEFORE_DETACHED)
    project("det")
    project("on")
    @db[:projects].where(slug: "det").update(branch: "")
    migrate
    assert_equal({ "det" => [nil, nil], "on" => ["main", nil] },
                 @db[:projects].select_hash(:slug, %i[branch detached_sha]).transform_values(&:to_a))
    migrate(BEFORE_DETACHED)
    refute_includes @db.schema(:projects).map(&:first), :detached_sha
    migrate
  end

  # v13 = the progress watch's stretch on the card, + the scanner's branch tips; both roll back
  def test_v13_progress_watch_columns_roll_back
    pw = %i[progress_at progress_marks progress_pinged_at progress_commented_at progress_stale_at progress_error]
    migrate
    assert_equal pw, @db.schema(:cards).map(&:first) & pw
    assert_includes @db.schema(:projects).map(&:first), :branch_tips
    migrate(BEFORE_PROGRESS)
    assert_empty @db.schema(:cards).map(&:first) & pw
    refute_includes @db.schema(:projects).map(&:first), :branch_tips
    migrate
    assert_equal pw, @db.schema(:cards).map(&:first) & pw
  end

  # review round 1: v12 adds lead_id / needs_lead / lead_key_digest and the CHECK, rewrites the newest agent
  # settings revision as a new one (lead-first), and rolls back only with no open session under a lead and no revision
  # saved after its own — then the pre-463 revision is the newest again
  def test_v12_lead_first_checks_rewrites_the_revision_and_rolls_back
    migrate(BEFORE_LEAD_FIRST)
    old = pre_lead_first_settings
    @db[:agent_settings].insert(doc: JSON.generate(old), author: "op", created_at: 1)
    migrate
    v12 = %i[lead_id needs_lead lead_key_digest]
    assert_equal v12, @db.schema(:agent_sessions).map(&:first) & v12
    row = { session: "w", socket: "default", project_slug: "p", type_key: "worker", launcher_key: "fullclaude",
            agent_name: "worker-w", launched_by: "op", launched_at: 1, }
    assert_raises(Sequel::CheckConstraintViolation, Sequel::ConstraintViolation) do
      @db[:agent_sessions].insert(row.merge(needs_lead: 1, lead_id: nil))
    end
    newest = @db[:agent_settings].reverse(:id).first
    assert_equal "migration 20261207463000", newest[:author]
    doc = JSON.parse(newest[:doc])
    assert_equal [nil, "lead", "lead", nil], doc["agent_types"].map { |t| t["under"] }
    assert_equal [nil, nil, nil, true], doc["agent_types"].map { |t| t["standalone"] }
    assert_rollback_refused_while_lead_first_is_in_use(row, newest)
    migrate(BEFORE_LEAD_FIRST)
    assert_empty @db.schema(:agent_sessions).map(&:first) & v12
    back = @db[:agent_settings].reverse(:id).first
    assert_equal ["migration 20261207463000 rollback", old], [back[:author], JSON.parse(back[:doc])]
    migrate
    assert_equal "lead", JSON.parse(@db[:agent_settings].reverse(:id).first[:doc])["agent_types"][1]["under"]
  end

  def pre_lead_first_settings
    fixture = YAML.safe_load_file(File.expand_path("../fixtures/agents.yml", __dir__))
    fixture.merge("agent_types" => fixture["agent_types"].map do |t|
      case t["key"]
      when "lead" then t.merge("takes" => ["gate"])
      when "worker" then t.except("under").merge("launcher_follows" => "lead", "spawn_launcher" => "fullclaude",
                                                 "spawns_for" => %w[queued working review gate])
      when "team" then t.except("under").merge("launcher_follows" => "lead")
      else t.except("standalone")
      end
    end)
  end

  def assert_rollback_refused_while_lead_first_is_in_use(row, newest)
    # refused while a session runs under a lead
    lead = @db[:agent_sessions].insert(row.merge(session: "l", type_key: "lead", agent_name: "claude-l"))
    w = @db[:agent_sessions].insert(row.merge(needs_lead: 1, lead_id: lead))
    e = assert_raises(StandardError) { migrate(BEFORE_LEAD_FIRST) }
    assert_match(/rollback refused: 1 open agent session\(s\) run under a lead/, e.message)
    @db[:agent_sessions].where(id: [lead, w]).update(ended_at: 2)
    # refused while a lead-first revision was saved after the migration's
    later = @db[:agent_settings].insert(doc: newest[:doc], author: "op", created_at: 3)
    e = assert_raises(StandardError) { migrate(BEFORE_LEAD_FIRST) }
    assert_match(/rollback refused: agent settings revision\(s\) #{later} saved after migration 20261207463000/, e.message)
    @db[:agent_settings].where(id: later).delete
  end

  # 2026-11-24, the operator: "add naming to the busyyaks sessions … start them with BY so we can easily identify and
  # isolate them" — an existing install's newest agent settings revision gets `by_` on every session_name as a NEW
  # revision (no hand import), a prefixed one is left alone, and the rollback brings the old one back
  def test_existing_agent_settings_get_the_by_prefix_as_a_new_revision
    migrate(BEFORE_BY_PREFIX)
    fixture = YAML.safe_load_file(File.expand_path("../fixtures/agents.yml", __dir__))
    old = fixture.merge("agent_types" => fixture["agent_types"].map do |t|
      t.merge("session_name" => t["session_name"].delete_prefix("by_"))
    end)
    @db[:agent_settings].insert(doc: JSON.generate(old), author: "op", created_at: 1)
    migrate
    newest = @db[:agent_settings].reverse(:id).first
    assert_equal "migration 20261224600000 (by_ session names)", newest[:author]
    assert_equal %w[by_{slug}_teamlead by_{slug}_worker by_{slug}_team by_{slug}],
                 JSON.parse(newest[:doc])["agent_types"].map { |t| t["session_name"] }
    later = @db[:agent_settings].insert(doc: newest[:doc], author: "op", created_at: 3)
    e = assert_raises(StandardError) { migrate(BEFORE_BY_PREFIX) }
    assert_match(/rollback refused: 1 agent settings revision\(s\) saved after migration 20261224600000/, e.message)
    @db[:agent_settings].where(id: later).delete
    migrate(BEFORE_BY_PREFIX)
    back = @db[:agent_settings].reverse(:id).first
    assert_equal ["migration 20261224600000 (by_ session names) rollback", old], [back[:author], JSON.parse(back[:doc])]
    # a newest revision that has the prefix already: up writes nothing
    @db[:agent_settings].insert(doc: newest[:doc], author: "op", created_at: 4)
    n = @db[:agent_settings].count
    migrate
    assert_equal n, @db[:agent_settings].count, "a prefixed revision is left alone: no new row"
    assert_equal "op", @db[:agent_settings].reverse(:id).first[:author]
  end

  # card 747: the daily report's context window is the gateway's — the newest revision loses `context_length` as a NEW
  # revision, a revision without it is left alone, and the rollback brings the old one back while nothing came after
  def test_the_daily_report_context_length_setting_goes_as_a_new_revision
    migrate(BEFORE_GATEWAY_CONTEXT)
    old = { "schedule" => "daily", "cutoff" => "23:30", "probe_timeout" => 5, "run_timeout" => "90m",
            "gateway" => "http://g/v1", "model" => "served", "agent_model" => "served", "context_length" => 131_072,
            "runner" => { "type" => "hermes", "command" => "hermes", "home" => "/h", "max_children" => 2 }, }
    @db[:daily_report_settings].insert(doc: JSON.generate(old), author: "op", created_at: 1)
    migrate
    newest = @db[:daily_report_settings].reverse(:id).first
    assert_equal "migration 20261231752200 (daily report: context window from the gateway)", newest[:author]
    assert_equal old.except("context_length"), JSON.parse(newest[:doc])
    later = @db[:daily_report_settings].insert(doc: newest[:doc], author: "op", created_at: 3)
    e = assert_raises(StandardError) { migrate(BEFORE_GATEWAY_CONTEXT) }
    assert_match(/rollback refused: 1 daily report settings revision\(s\) saved after migration 20261231752200/, e.message)
    @db[:daily_report_settings].where(id: later).delete
    migrate(BEFORE_GATEWAY_CONTEXT)
    back = @db[:daily_report_settings].reverse(:id).first
    assert_equal ["migration 20261231752200 (daily report: context window from the gateway) rollback", old],
                 [back[:author], JSON.parse(back[:doc])]
    # a newest revision without the key: up writes nothing
    @db[:daily_report_settings].insert(doc: JSON.generate(old.except("context_length")), author: "op", created_at: 4)
    n = @db[:daily_report_settings].count
    migrate
    assert_equal n, @db[:daily_report_settings].count
    assert_equal "op", @db[:daily_report_settings].reverse(:id).first[:author]
  end

  # Aurora is the default — an untouched Appearance (only the dark seed) gets an Aurora revision; one anybody
  # saved is left alone; the rollback removes it again, refused once someone saved after it
  def test_an_untouched_appearance_becomes_aurora_and_a_chosen_one_is_kept
    migrate(BEFORE_AURORA)
    # 20261231752000 still writes what it shipped: the dark seed, as a literal
    assert_equal({ "skin" => "dark", "font" => nil, "text" => nil, "backgrounds" => {} },
                 JSON.parse(@db[:appearance_settings].order(:id).first[:doc]))
    migrate(BEFORE_DENSITY)
    rows = @db[:appearance_settings].order(:id).all
    assert_equal ["migration 20261231752000", "migration 20261231763000"], rows.map { _1[:author] }
    assert_equal({ "skin" => "aurora", "font" => nil, "text" => nil, "backgrounds" => {} }, JSON.parse(rows.last[:doc]))
    later = @db[:appearance_settings].insert(doc: rows.last[:doc], author: "op", created_at: 2)
    e = assert_raises(StandardError) { migrate(BEFORE_AURORA) }
    assert_match(/rollback refused: 1 appearance revision\(s\) saved after migration 20261231763000/, e.message)
    @db[:appearance_settings].where(id: later).delete
    migrate(BEFORE_AURORA)
    assert_equal ["migration 20261231752000"], @db[:appearance_settings].select_map(:author)
    # someone chose (light): up writes nothing
    @db[:appearance_settings].insert(doc: JSON.generate("skin" => "light", "font" => nil, "text" => nil,
                                                        "backgrounds" => {}), author: "op", created_at: 3)
    migrate(BEFORE_DENSITY)
    assert_equal ["migration 20261231752000", "op"], @db[:appearance_settings].order(:id).select_map(:author)
  end

  # Appearance gains density: the newest revision of before gets a successor that is the same document with
  # density: comfortable (what it showed); the rollback removes it, refused once someone saved after it
  def test_the_newest_appearance_gets_a_comfortable_successor_and_the_rollback_removes_it
    migrate(BEFORE_DENSITY)
    @db[:appearance_settings].insert(doc: JSON.generate("skin" => "light", "font" => "mono", "text" => nil,
                                                        "backgrounds" => { "aurora" => "none" }),
                                     author: "op", created_at: 2)
    before = @db[:appearance_settings].order(:id).select_map(:doc)
    migrate
    rows = @db[:appearance_settings].order(:id).all
    assert_equal "migration 20261232063000", rows.last[:author]
    assert_equal({ "skin" => "light", "font" => "mono", "text" => nil, "backgrounds" => { "aurora" => "none" },
                   "density" => "comfortable", }, JSON.parse(rows.last[:doc]))
    assert_equal before, rows[0..-2].map { _1[:doc] } # every earlier revision is as it was written
    later = @db[:appearance_settings].insert(doc: rows.last[:doc], author: "op", created_at: 3)
    e = assert_raises(StandardError) { migrate(BEFORE_DENSITY) }
    assert_match(/rollback refused: 1 appearance revision\(s\) saved after migration 20261232063000/, e.message)
    @db[:appearance_settings].where(id: later).delete
    migrate(BEFORE_DENSITY)
    assert_equal before, @db[:appearance_settings].order(:id).select_map(:doc)
  end

  # … and a newest revision that already names its density keeps it: no successor (it would put comfortable over a
  # chosen compact), and the rollback finds nothing of the migration's to remove
  def test_an_appearance_that_names_its_density_gets_no_successor
    migrate(BEFORE_DENSITY)
    @db[:appearance_settings].insert(doc: JSON.generate("skin" => "light", "font" => nil, "text" => nil,
                                                        "density" => "compact", "backgrounds" => {}),
                                     author: "op", created_at: 2)
    before = @db[:appearance_settings].order(:id).select_map(%i[doc author])
    migrate
    assert_equal before, @db[:appearance_settings].order(:id).select_map(%i[doc author])
    migrate(BEFORE_DENSITY)
    assert_equal before, @db[:appearance_settings].order(:id).select_map(%i[doc author])
  end

  # engine v20 — a comment's run metrics; the rollback drops the column (re-read from the transcripts)
  def test_v20_adds_the_comment_metrics_and_the_rollback_drops_them
    migrate(20_261_230_744_000)
    refute_includes @db.schema(:card_activity).map(&:first), :metrics
    migrate
    assert_includes @db.schema(:card_activity).map(&:first), :metrics
    migrate(20_261_230_744_000)
    refute_includes @db.schema(:card_activity).map(&:first), :metrics
  end

  # engine v21 — sub-boards: cards.split_from and boards.branch; the rollback drops both
  def test_v21_adds_the_sub_board_columns_and_the_rollback_drops_them
    migrate(20_261_231_823_000)
    refute_includes @db.schema(:cards).map(&:first), :split_from
    refute_includes @db.schema(:boards).map(&:first), :branch
    migrate
    assert_includes @db.schema(:cards).map(&:first), :split_from
    assert_includes @db.schema(:boards).map(&:first), :branch
    migrate(20_261_231_823_000)
    refute_includes @db.schema(:cards).map(&:first), :split_from
    refute_includes @db.schema(:boards).map(&:first), :branch
  end

  # engine v23 — boards.ci_required (the checks that gate each repo's PR, stored with the board); no data step;
  # the rollback drops the column
  def test_v23_adds_boards_ci_required_and_the_rollback_drops_it
    migrate(20_261_231_830_000)
    refute_includes @db.schema(:boards).map(&:first), :ci_required
    migrate
    assert_includes @db.schema(:boards).map(&:first), :ci_required
    @db[:boards].insert(project_slug: "p", updated_by: "x", updated_at: 1, created_at: 1)
    assert_nil @db[:boards].where(project_slug: "p").get(:ci_required), "no data step: every board starts with none"
    migrate(20_261_231_830_000)
    refute_includes @db.schema(:boards).map(&:first), :ci_required
  end

  # engine v24 — cards.approve_when_green_at / _by / _head (the operator's stored approval); no data step; the
  # rollback drops the three columns
  def test_v24_adds_the_stored_approval_columns_and_the_rollback_drops_them
    stored = %i[approve_when_green_at approve_when_green_by approve_when_green_head]
    migrate(20_261_231_929_000)
    assert_empty @db.schema(:cards).map(&:first) & stored
    migrate
    assert_equal stored, @db.schema(:cards).map(&:first) & stored
    migrate(20_261_231_929_000)
    assert_empty @db.schema(:cards).map(&:first) & stored
  end

  # an existing install's newest revision gets each launcher's `models` and the subagents as a NEW revision —
  # the lists empty and every subagent's model null (a deployment's ids are not knowable here: its launches are refused
  # per pair until the operator sets them); the overrides table is made; the rollback brings the old revision back
  def test_existing_agent_settings_get_the_model_keys_as_a_new_revision_and_overrides_a_table
    migrate(BEFORE_AGENT_MODELS)
    refute @db.table_exists?(:project_models)
    fixture = YAML.safe_load_file(File.expand_path("../fixtures/agents.yml", __dir__))
    old = fixture.except("subagents").merge("launchers" => fixture["launchers"].map { |l| l.except("models") })
    @db[:agent_settings].insert(doc: JSON.generate(old), author: "op", created_at: 1)
    migrate(BEFORE_IMPLEMENT) # the implement role stacks a revision on top: its own test
    assert @db.table_exists?(:project_models)
    newest = @db[:agent_settings].reverse(:id).first
    assert_equal "migration 20261230744000 (models per harness: launcher models + subagents)", newest[:author]
    doc = JSON.parse(newest[:doc])
    assert_equal [[]] * 2, doc["launchers"].map { |l| l["models"] }
    assert_equal %w[qa reviewer critic security design audit supervisor], doc["subagents"].map { |s| s["key"] }
    assert(doc["subagents"].all? { |s| s["model"] == { "fullclaude" => nil, "localclaude" => nil } })
    assert_equal old["agent_types"], doc["agent_types"], "the types' models stay as they were"
    later = @db[:agent_settings].insert(doc: newest[:doc], author: "op", created_at: 3)
    e = assert_raises(StandardError) { migrate(BEFORE_AGENT_MODELS) }
    assert_match(/rollback refused: 1 agent settings revision\(s\) saved after migration 20261230744000/, e.message)
    @db[:agent_settings].where(id: later).delete
    migrate(BEFORE_AGENT_MODELS)
    back = @db[:agent_settings].reverse(:id).first
    assert_equal old, JSON.parse(back[:doc])
    refute @db.table_exists?(:project_models)
    # a newest revision that has the keys already (a fresh install's template): up writes nothing
    @db[:agent_settings].insert(doc: JSON.generate(fixture), author: "op", created_at: 4)
    n = @db[:agent_settings].count
    migrate(BEFORE_IMPLEMENT)
    assert_equal n, @db[:agent_settings].count, "a revision with the model keys is left alone: no new row"
  end

  # the worker's skill names the implement role — the newest revision gets it as a NEW revision, its model null
  # on every launcher (a launch is refused naming it until the operator sets it); a revision that has it (the
  # template) or no subagents at all is left alone; the rollback brings the old one back while nothing came after
  def test_the_implement_subagent_is_added_unset_as_a_new_revision
    migrate(BEFORE_IMPLEMENT)
    fixture = YAML.safe_load_file(File.expand_path("../fixtures/agents.yml", __dir__))
    old = fixture.merge("subagents" => fixture["subagents"].reject { |s| s["key"] == "implement" })
    @db[:agent_settings].insert(doc: JSON.generate(old), author: "op", created_at: 1)
    migrate
    newest = @db[:agent_settings].reverse(:id).first
    assert_equal "migration 20261231815000 (subagent role: implement)", newest[:author]
    doc = JSON.parse(newest[:doc])
    assert_equal old["subagents"] + [{ "key" => "implement", "model" => { "fullclaude" => nil, "localclaude" => nil } }],
                 doc["subagents"]
    assert_equal old.except("subagents"), doc.except("subagents"), "nothing else changes"
    later = @db[:agent_settings].insert(doc: newest[:doc], author: "op", created_at: 3)
    e = assert_raises(StandardError) { migrate(BEFORE_IMPLEMENT) }
    assert_match(/rollback refused: 1 agent settings revision\(s\) saved after migration 20261231815000/, e.message)
    @db[:agent_settings].where(id: later).delete
    migrate(BEFORE_IMPLEMENT)
    back = @db[:agent_settings].reverse(:id).first
    assert_equal ["migration 20261231815000 (subagent role: implement) rollback", old],
                 [back[:author], JSON.parse(back[:doc])]
    # a newest revision that has the role already (a fresh install's template): up writes nothing
    @db[:agent_settings].insert(doc: JSON.generate(fixture), author: "op", created_at: 4)
    n = @db[:agent_settings].count
    migrate
    assert_equal n, @db[:agent_settings].count, "a revision with the role is left alone: no new row"
  end

  # Gitea beside GitHub — the base_url column; an old GitHub row stays connected and an old no-provider row
  # still disconnects everything before it; the rollback refuses while a Gitea row exists, and gives per-provider
  # disconnect rows their old shape (provider null)
  def test_git_host_base_url_keeps_old_rows_as_they_read_and_rolls_back_only_without_gitea
    require "busyyaks/git_hosts"
    migrate(BEFORE_BASE_URL)
    refute_includes @db.schema(:git_host_connections).map(&:first), :base_url
    row = ->(provider, login, at, **more) {
      @db[:git_host_connections].insert(provider: provider, login: login, token_hint: "…t", author: "op", created_at: at,
                                        **more) }
    row.call("github", "octocat", 1)
    migrate
    assert_includes @db.schema(:git_host_connections).map(&:first), :base_url
    assert_equal [["github", "octocat", nil]], Busyyaks::GitHosts.connections(@db).map {
      _1.values_at(:provider, :login, :base_url) },
                 "an old GitHub row stays connected"
    row.call(nil, nil, 2)
    assert_empty Busyyaks::GitHosts.connections(@db), "an old no-provider row still disconnects"
    row.call("github", "octocat", 3)
    gitea = row.call("gitea", "bot", 4, base_url: "https://gitea.example.test")
    row.call("github", nil, 5) # the per-provider disconnect
    assert_equal ["gitea"], Busyyaks::GitHosts.connections(@db).map { _1[:provider] }
    e = assert_raises(StandardError) { migrate(BEFORE_BASE_URL) }
    assert_match(/rollback refused: git_host_connections holds Gitea rows/, e.message)
    @db[:git_host_connections].where(id: gitea).delete
    migrate(BEFORE_BASE_URL)
    refute_includes @db.schema(:git_host_connections).map(&:first), :base_url
    assert_equal [nil], @db[:git_host_connections].order(:id).select_map(:provider).last(1), "the old shape of a disconnect"
    assert_equal ["octocat"], @db[:git_host_connections].where(id: 3).select_map(:login), "history stays"
  end

  def test_a_revision_without_subagents_gets_no_implement_role
    migrate(BEFORE_IMPLEMENT)
    fixture = YAML.safe_load_file(File.expand_path("../fixtures/agents.yml", __dir__))
    @db[:agent_settings].insert(doc: JSON.generate(fixture.except("subagents")), author: "op", created_at: 1)
    migrate
    refute_includes @db[:agent_settings].select_map(:author), "migration 20261231815000 (subagent role: implement)",
                    "no subagents (before the models-per-harness step): left alone"
  end

  # 2026-11-25, the operator: "what's sub team? where is lead?" — the lead's rules were titled "Launch" (its label was
  # the button text): an existing install's newest revision gets "Team lead" on every lead type still labelled
  # "Launch", as a NEW revision (no hand import); a named one is left alone; the rollback brings the old one back
  def test_the_lead_labelled_launch_is_renamed_team_lead_as_a_new_revision
    migrate(BEFORE_TEAM_LEAD)
    fixture = YAML.safe_load_file(File.expand_path("../fixtures/agents.yml", __dir__))
    old = fixture.merge("agent_types" => fixture["agent_types"].map do |t|
      t["key"] == "lead" ? t.merge("label" => "Launch") : t
    end)
    @db[:agent_settings].insert(doc: JSON.generate(old), author: "op", created_at: 1)
    migrate
    newest = @db[:agent_settings].reverse(:id).first
    assert_equal "migration 20261225000000 (the lead's label: Team lead)", newest[:author]
    assert_equal ["Team lead", "Worker", "Sub team", "Plain"], JSON.parse(newest[:doc])["agent_types"].map { _1["label"] }
    assert_equal old.merge("agent_types" => fixture["agent_types"]), JSON.parse(newest[:doc]), "only the label changed"
    migrate(BEFORE_TEAM_LEAD)
    back = @db[:agent_settings].reverse(:id).first
    assert_equal old, JSON.parse(back[:doc])
    # a revision whose lead is named already: nothing written
    @db[:agent_settings].insert(doc: JSON.generate(fixture), author: "op", created_at: 4)
    n = @db[:agent_settings].count
    migrate
    assert_equal n, @db[:agent_settings].count
  end

  # only a LEAD (a type another runs under) labelled "Launch" is renamed: a worker or a plain session the operator
  # chose to call "Launch" keeps its label — it is a name, not the old button text on the lead
  def test_only_the_lead_labelled_launch_is_renamed
    fixture = YAML.safe_load_file(File.expand_path("../fixtures/agents.yml", __dir__))
    labelled = fixture.merge("agent_types" => fixture["agent_types"].map { |t| t.merge("label" => "Launch") })
    named = Busyyaks::AgentSettings.lead_named(labelled)
    assert_equal({ "lead" => "Team lead", "worker" => "Launch", "team" => "Launch", "plain" => "Launch" },
                 named["agent_types"].to_h { [_1["key"], _1["label"]] })
    assert_nil Busyyaks::AgentSettings.lead_named(fixture), "nothing to rename: no new revision"
  end

  # The Launch bar never offers Worker: an existing install's newest revision gets `launchable: false` on the worker
  # and "Launch team lead" as the lead's button text, as a NEW revision; one that says either already is left alone;
  # the rollback brings the old one back
  def test_the_launch_bar_never_offers_worker_after_the_migration
    migrate(BEFORE_LAUNCH_BAR)
    fixture = YAML.safe_load_file(File.expand_path("../fixtures/agents.yml", __dir__))
    old = fixture.merge("agent_types" => fixture["agent_types"].map { |t| t.except("launchable", "launch_label") })
    @db[:agent_settings].insert(doc: JSON.generate(old), author: "op", created_at: 1)
    migrate
    newest = @db[:agent_settings].reverse(:id).first
    assert_equal "migration 20261225100000 (Launch bar: worker spawn-only, Launch team lead)", newest[:author]
    assert_equal fixture, JSON.parse(newest[:doc]), "only the two keys changed"
    file = Busyyaks::AgentSettings.file_hash(File.expand_path("../fixtures/kanban.yml", __dir__))
    cfg = Busyyaks::AgentSettings.host(file, fixture)
    assert_equal [false, nil], [cfg.agent_type("worker").launchable, cfg.agent_type("worker").launch_label]
    assert_equal "Launch team lead", cfg.agent_type("lead").launch_label
    migrate(BEFORE_LAUNCH_BAR)
    assert_equal old, JSON.parse(@db[:agent_settings].reverse(:id).first[:doc])
    @db[:agent_settings].insert(doc: JSON.generate(fixture), author: "op", created_at: 4)
    n = @db[:agent_settings].count
    migrate
    assert_equal n, @db[:agent_settings].count, "a revision that says the keys already: nothing written"
    chosen = old.merge("agent_types" => old["agent_types"].map { |t| t["key"] == "worker" ? t.merge("launchable" => true) : t })
    out = Busyyaks::AgentSettings.launch_bar(chosen)
    assert(out["agent_types"].find { |t| t["key"] == "worker" }["launchable"], "the operator's own choice is kept")
  end

  # The migrator loads a migration file more than once (on boot: "already initialized constant LEAD_LABEL_AUTHOR"):
  # no migration assigns a top-level constant — its values are local variables of the file
  def test_no_migration_defines_a_top_level_constant
    offenders = Dir[File.expand_path("../../config/db/migrate/*.rb", __dir__)].flat_map do |f|
      File.readlines(f).each_with_index.filter_map do |l, i|
        "#{File.basename(f)}:#{i + 1}: #{l.strip}" if l.match?(/\A[A-Z][A-Za-z0-9_]*\s*(\|\|)?=[^=~]/)
      end
    end
    assert_empty offenders
  end

  # a board saved before v7 has NULL in the new column: it reads as its column types' defaults
  def test_rows_from_before_v7_read_as_the_type_defaults
    migrate
    project("p")
    store.board_of("p")
    @db[:board_columns].update(hide_after_hours: nil)
    assert_equal({ "backlog" => 168, "merged" => 24, "qa" => 72 },
                 store.board_of("p").hide_after_hours.slice("backlog", "merged", "qa"))
  end

  # ── workflow v3 (20261122000000): Schema v8 + BoardRepo#migrate_v3! over every stored board ────────────────────────

  def board_fixture(name)
    JSON.parse(File.read(File.expand_path("../../vendor/agents_kanban/fixtures/boards/#{name}.board.json", __dir__)))
  end
  def v2 = board_fixture("legacy_v2")
  def v3 = board_fixture("mirror_v3") # the v3 migration's target (frozen); 20261130000000 renames it to local_v3

  # a workflow v2 board written as rows (the engine refuses v2 types as a Board now): what a live DB holds before v3
  def write_v2_board(slug, shape)
    @db[:boards].where(project_slug: slug).delete
    @db[:board_columns].where(project_slug: slug).delete
    @db[:board_transitions].where(project_slug: slug).delete
    @db[:boards].insert(project_slug: slug, updated_by: "op", updated_at: 5, created_at: 5)
    shape["columns"].each_with_index do |c, i|
      # (a v8 table: the graph positions are still there, NOT NULL — the serpentine the v6 – v8 editor seeded)
      @db[:board_columns].insert(project_slug: slug, key: c["key"], label: c["label"], type: c["type"], position: i,
                                 **AgentsKanban::Schema.legacy_xy(i), hide_after_hours: c["hide_after_hours"])
    end
    shape["transitions"].each_with_index do |t, i|
      @db[:board_transitions].insert(project_slug: slug, position: i, name: t["name"], from_keys: JSON.generate(t["from"]),
                                     to_key: t["to"], by: t["by"])
    end
  end

  def v2_coding
    cols = [%w[backlog Backlog parked], ["todo", "To do", "queued"], ["human_input", "Human input", "asks_operator"],
            ["doing", "In progress", "working"], %w[qa QA review], ["human_check", "Human Check", "handoff"],
            ["ready", "Ready to merge", "approved"], %w[merged Merged done],]
    { "columns" => cols.each_with_index.map { |(k, l, t), i| { "key" => k, "label" => l, "type" => t, "x" => i, "y" => 0 } },
      "transitions" => [{ "name" => "Ask the operator", "from" => %w[doing qa], "to" => "human_input", "by" => "agent" },
                        { "name" => "Answer", "from" => "human_input", "to" => "doing", "by" => "any" },
                        { "name" => "Approve", "from" => "human_check", "to" => "ready", "by" => "operator" },
                        { "name" => "Merge", "from" => "ready", "to" => "merged", "by" => "any" },
                        { "name" => "Move", "from" => "*", "to" => "*", "by" => "any" },], }
  end

  def card(slug, column, title, **more)
    now = 100
    @db[:cards].insert({ project_slug: slug, column: column, position: 0, title: title, notes: "", labels: "[]",
                         created_by: "op", created_at: now, updated_at: now, }.merge(more))
  end

  def test_v3_migrates_every_board_mechanically_and_reshapes_the_private_boards_by_their_columns
    migrate(BEFORE_V3)
    %w[g/r m/p plain].each { |s| project(s) }
    write_v2_board("", v2_coding)
    write_v2_board("plain", v2_coding)
    write_v2_board("m/p", v2)
    asked = card("plain", "human_input", "asked", question: "Which?", asked_at: 50, asked_by: "lead")
    @db[:card_activity].insert(card_id: asked, kind: "move", body: "In progress → Human input", author: "lead", created_at: 60)
    stale = card("plain", "qa", "stale", asked_at: 40, asked_by: "lead", question: "old")
    checked = card("plain", "human_check", "checked")
    approved = card("m/p", "approved_mirror", "approved")
    deployed = card("m/p", "deployed", "deployed", archived_at: 90)
    out, = migrate(BEFORE_LOCAL)
    assert_includes applied, V3
    assert_includes out, "1 mirror boards reshaped: m/p"
    assert_the_boards_became_v3
    rows = @db[:cards].to_h { |c| [c[:id], c] }
    assert_equal ["doing", 50, "Which?"], rows[asked].values_at(:column, :asked_at, :question), "returned, flag kept"
    assert_equal ["qa", nil, nil], rows[stale].values_at(:column, :asked_at, :question), "an answered question loses its flag"
    assert_equal "human_check", rows[checked][:column]
    assert_equal %w[mirror_merged deploy_check], [rows[approved][:column], rows[deployed][:column]], "archived cards move too"
    assert_includes @db.schema(:cards).map(&:first), :blocked_at
    assert_includes @db.schema(:cards).map(&:first), :review_rounds
    # the migrated boards read as v3 boards: the approval step is the Approve edge, Human input is gone
    b = store.board_of("plain")
    assert_equal [%w[human_check ready merged Approve]], b.approvals.map { |a| [a.from, a.to, a.then, a.name] }
    assert_equal %w[human_check ready], b.waiting
    assert_equal 3, store.board_of("m/p").approvals.size
  end

  def assert_the_boards_became_v3
    cols = ->(slug) { @db[:board_columns].where(project_slug: slug).order(:position).select_map(%i[key type]) }
    assert_equal [%w[backlog parked], %w[todo queued], %w[doing working], %w[qa review], %w[human_check gate],
                  %w[ready gate], %w[merged done],], cols.("")
    assert_equal cols.(""), cols.("plain")
    assert_equal v3["columns"].map { |c| [c["key"], c["type"]] }, cols.("m/p")
    # the catch-all "Move" split v19-safe: agents everywhere but Backlog, the operator from Backlog
    assert_equal %w[Approve Merge Move Move],
                 @db[:board_transitions].where(project_slug: "plain").order(:position).select_map(:name)
  end

  # ── local naming (20261130000000): the enrolment columns + the v3 private board's keys and labels ─────────

  # the suite's host config with review_loop.columns naming the old (mirror_) keys — what a pre-#249 kanban.yml says
  def with_old_review_loop
    path = File.join(@dir, "kanban-pre249.yml")
    File.write(path, File.read(ENV.fetch("KANBAN_CONFIG")).gsub("local_agent_review", "mirror_agent_review"))
    was = ENV.fetch("KANBAN_CONFIG")
    ENV["KANBAN_CONFIG"] = path
    yield
  ensure
    ENV["KANBAN_CONFIG"] = was
  end

  def test_local_naming_renames_the_private_board_and_the_enrolment_columns_and_down_restores_them
    migrate(BEFORE_LOCAL)
    %w[m/p plain].each { |s| project(s) }
    store.board_of("plain")
    host = Busyyaks::AgentSettings.migration_host(Busyyaks::Kanban::CONFIG_PATH)
    repo = AgentsKanban::BoardRepo.new(@db, tables: AgentsKanban::Schema.tables(""), host: host, known: ->(_) { true })
    repo.save("m/p", v3, by: "op", cards_in: ->(*) { {} })
    @db[:projects].where(slug: "m/p").update(mirror_mode: "own", mirror_repo: "https://github.com/o/p_local.git")
    rounds = JSON.generate("mirror_agent_review" => 2)
    c = card("m/p", "mirror_human_review", "waiting", review_rounds: rounds)
    @db[:card_activity].insert(card_id: c, kind: "move", body: "Mirror: Agent review → Mirror: Human review", author: "a",
                               created_at: 60)
    out, = migrate
    assert_includes applied, LOCAL
    assert_includes out, "local naming: 1 boards renamed"
    keys = ->(slug) { @db[:board_columns].where(project_slug: slug).order(:position).select_map(%i[key label]) }
    assert_equal board_fixture("local_v3")["columns"].map { |x| x.values_at("key", "label") }, keys.("m/p")
    assert_equal keys.(""), keys.("plain"), "a coding board is untouched"
    assert_includes @db[:board_transitions].where(project_slug: "m/p").select_map(:name), "Open local PR"
    assert_equal ["local_human_review", '{"local_agent_review":2}'], @db[:cards].where(id: c).get(%i[column review_rounds])
    assert_equal ["Local: Agent review → Local: Human review"], @db[:card_activity].where(card_id: c).select_map(:body)
    assert_equal ["own", "https://github.com/o/p_local.git"], @db[:projects].where(slug: "m/p").get(%i[local_mode local_repo])
    assert_equal 3, store.board_of("m/p").approvals.size

    assert_local_naming_rolls_back(c, keys)
  end

  def assert_local_naming_rolls_back(c, keys)
    e = assert_raises(Sequel::Error) { migrate(BEFORE_LOCAL) }
    assert_match(/review_loop.columns names local_agent_review, which this rollback renames back .*restore the pre-#249/,
                 e.message)
    assert_includes applied, LOCAL, "refused: nothing rolled back"
    with_old_review_loop { migrate(BEFORE_LOCAL) }
    refute_includes applied, LOCAL
    assert_equal v3["columns"].map { |x| x.values_at("key", "label") }, keys.("m/p")
    assert_equal ["mirror_human_review", '{"mirror_agent_review":2}'], @db[:cards].where(id: c).get(%i[column review_rounds])
    assert_equal ["Mirror: Agent review → Mirror: Human review"], @db[:card_activity].where(card_id: c).select_map(:body)
    assert_equal ["own", "https://github.com/o/p_local.git"], @db[:projects].where(slug: "m/p").get(%i[mirror_mode mirror_repo])
  end

  def test_local_naming_refuses_a_config_that_still_names_the_old_review_key
    migrate(BEFORE_LOCAL)
    project("m/p")
    store.board_of("m/p")
    host = Busyyaks::AgentSettings.migration_host(Busyyaks::Kanban::CONFIG_PATH)
    AgentsKanban::BoardRepo.new(@db, tables: AgentsKanban::Schema.tables(""), host: host, known: ->(_) { true })
                           .save("m/p", v3, by: "op", cards_in: ->(*) { {} })
    e = assert_raises(Sequel::Error) { with_old_review_loop { migrate } }
    assert_match(/review_loop.columns names mirror_agent_review, which this migration renames \(local_agent_review\)/,
                 e.message)
    refute_includes applied, LOCAL
    assert_includes @db[:board_columns].where(project_slug: "m/p").select_map(:key), "mirror_agent_review", "nothing renamed"
  end

  def test_local_naming_with_no_private_board_renames_only_the_columns
    migrate(BEFORE_LOCAL)
    project("plain")
    store.board_of("plain")
    out, = migrate
    assert_includes out, "local naming: 0 boards renamed"
    assert_includes @db.schema(:projects).map(&:first), :local_error
    migrate(BEFORE_LOCAL)
    assert_includes @db.schema(:projects).map(&:first), :mirror_error
  end

  def test_v3_refuses_a_human_input_card_whose_origin_the_log_does_not_name
    migrate(BEFORE_V3)
    project("plain")
    write_v2_board("", v2_coding)
    write_v2_board("plain", v2_coding)
    id = card("plain", "human_input", "orphan", asked_at: 50)
    e = assert_raises(Sequel::Error, AgentsKanban::Invalid) { migrate }
    assert_match(/card ##{id} \(plain\) sits in Human input and the activity log does not say/, e.message)
    refute_includes applied, V3
    assert_equal "human_input", @db[:cards].where(id: id).get(:column), "nothing moved"
  end

  def test_v3_down_is_refused_and_names_the_backup
    migrate
    e = assert_raises(Sequel::Error) { migrate(BEFORE_V3) }
    assert_match(/irreversible: workflow v3 .*Restore the pre-deploy backup/m, e.message)
    assert_includes applied, V3
  end

  # the cards in flight get the PRs the old lookup read as assignments (metadata prs.<role>), once
  def test_assigned_prs_carry_the_cards_in_flight_over
    migrate(BEFORE_PRS)
    enrol_mp_beside_plain
    lpr = "https://github.com/o/p_local/pull/5"
    ppr = "https://github.com/o/p/pull/9"
    local = card("m/p", "deploy_check", "local in pr_url", pr_url: lpr)
    public = card("m/p", "public_agent_review", "public in pr_url", pr_url: ppr, metadata: JSON.generate("x" => 1))
    @db[:card_activity].insert(card_id: public, kind: "handoff", body: "handed to Local: Deploy check: PR #{lpr}",
                               author: "a", created_at: 50)
    kept = card("m/p", "awaiting_merge", "already assigned", pr_url: ppr,
                                         metadata: JSON.generate("prs" => { "public" => "https://github.com/o/p/pull/8" }))
    plain = card("plain", "human_check", "plain", pr_url: "https://github.com/o/plain/pull/3")
    other = card("plain", "doing", "a PR of another repo", pr_url: "https://github.com/x/y/pull/1")
    junk = card("plain", "doing", "not a PR URL", pr_url: "https://github.com/x/y/pull/1/files")
    none = card("m/p", "doing", "no PR")
    seed_github_reads
    out, = migrate(BEFORE_PR_LISTS)
    assert_includes out, "cards_assigned_prs: 4 card(s) carried over"
    meta = ->(id) { (m = @db[:cards].where(id: id).get(:metadata)) && JSON.parse(m) }
    assert_equal({ "prs" => { "local" => lpr } }, meta.(local))
    assert_equal({ "x" => 1, "prs" => { "local" => lpr, "public" => ppr } }, meta.(public), "local from the handoff")
    assert_equal({ "prs" => { "public" => "https://github.com/o/p/pull/8" } }, meta.(kept),
                 "an assigned role is kept")
    assert_prs_of_other_cards(meta, plain, other, junk, none)
    assert_equal ["pr:9"], @db[:gh_pr_states].select_map(:ref)
    assert_empty @db[:gh_pr_checks].all
    migrate(BEFORE_PRS)
    assert_equal({ "prs" => { "local" => lpr } }, meta.(local), "down keeps the assignments")
  end

  def enrol_mp_beside_plain
    %w[m/p plain].each { |s| project(s) }
    local_remote = "git@github.com:o/p_local.git"
    @db[:projects].where(slug: "m/p").update(local_mode: "own", local_repo: local_remote, pr_remote: local_remote,
                                             public_repo: "https://github.com/o/p.git")
  end

  def seed_github_reads
    @db[:gh_pr_states].insert(repo: "o/p", ref: "head:o:pub/card-1", requested_at: 1)
    @db[:gh_pr_states].insert(repo: "o/p", ref: "pr:9", requested_at: 1)
    @db[:gh_pr_checks].insert(repo: "o/p", ref: "branch:card/1-x", requested_at: 1)
  end

  def assert_prs_of_other_cards(meta, plain, other, junk, none)
    assert_equal({ "prs" => { "pr" => "https://github.com/o/plain/pull/3" } }, meta.(plain))
    assert_equal({ "prs" => { "pr" => "https://github.com/x/y/pull/1" } }, meta.(other), "its URL names the repo")
    assert_nil meta.(junk)
    assert_nil meta.(none)
  end

  # v15 adds cards.on_hold_at / on_hold_by; the rollback drops both (a held card is a live card again)
  def test_v15_adds_the_hold_and_the_rollback_drops_it
    hold = %i[on_hold_at on_hold_by]
    migrate(BEFORE_HOLD)
    assert_empty @db.schema(:cards, reload: true).map(&:first) & hold
    migrate
    assert_equal hold, @db.schema(:cards, reload: true).map(&:first) & hold
    project("p")
    id = card("p", "doing", "held", on_hold_at: 50, on_hold_by: "op")
    migrate(BEFORE_HOLD)
    assert_empty @db.schema(:cards, reload: true).map(&:first) & hold
    assert_equal "doing", @db[:cards].where(id: id).get(:column), "the card itself is kept"
  end

  # v22 adds cards.ack_at / ack_by; the rollback (back to v21) drops both (an acknowledged card waits for the
  # operator again). The step replays v17..v21 (idempotent): v17 needs the lead types off the newest agent settings
  # revision once an open card is assigned to a registered agent — a worker keeps its assignee, a lead's is cleared once
  def test_v22_adds_the_acknowledge_and_the_rollback_drops_it
    ack = %i[ack_at ack_by]
    migrate(BEFORE_ACKNOWLEDGE)
    assert_empty @db.schema(:cards, reload: true).map(&:first) & ack
    assert_includes @db.schema(:cards).map(&:first), :split_from, "v21 (sub-boards) is in place"
    fixture = YAML.safe_load_file(File.expand_path("../fixtures/agents.yml", __dir__))
    @db[:agent_settings].insert(doc: JSON.generate(fixture), author: "op", created_at: 1)
    project("p")
    %w[lead worker].each do |type|
      @db[:agent_sessions].insert(session: "p_#{type}", socket: "default", project_slug: "p", type_key: type,
                                  launcher_key: "x", agent_name: "#{type}-p", launched_by: "op", launched_at: 1,
                                  needs_lead: 0)
    end
    worker = card("p", "doing", "worker's", assignee: "worker-p", owner_session: "p_worker")
    migrate
    assert_equal ack, @db.schema(:cards, reload: true).map(&:first) & ack
    assert_equal "worker-p", @db[:cards].where(id: worker).get(:assignee), "a worker stays the assignee"
    id = card("p", "human_check", "waiting", ack_at: 50, ack_by: "op")
    migrate(BEFORE_ACKNOWLEDGE)
    assert_empty @db.schema(:cards, reload: true).map(&:first) & ack
    assert_equal "human_check", @db[:cards].where(id: id).get(:column), "the card itself is kept"
    assert_includes @db.schema(:cards).map(&:first), :split_from, "v21 is kept by the rollback"
    assert_equal "worker-p", @db[:cards].where(id: worker).get(:assignee), "the open assigned card is untouched"
    migrate
    assert_equal ack, @db.schema(:cards, reload: true).map(&:first) & ack, "and forward again"
  end

  # v16 adds board_columns.requires_green_ci (null = no gate asks CI); the rollback drops it, the columns kept
  def test_v16_adds_requires_green_ci_and_the_rollback_drops_it
    migrate(BEFORE_GREEN_CI)
    refute_includes @db.schema(:board_columns, reload: true).map(&:first), :requires_green_ci
    migrate
    assert_includes @db.schema(:board_columns, reload: true).map(&:first), :requires_green_ci
    n = @db[:board_columns].count
    assert_operator n, :>, 0, "the template's columns"
    assert_equal [nil], @db[:board_columns].distinct.select_map(:requires_green_ci), "no gate asks CI after the step"
    @db[:board_columns].where(type: "gate").update(requires_green_ci: 1)
    migrate(BEFORE_GREEN_CI)
    refute_includes @db.schema(:board_columns, reload: true).map(&:first), :requires_green_ci
    assert_equal n, @db[:board_columns].count, "the columns themselves are kept"
  end

  # card 612: v17 clears every open card's lead assignee (the agent settings' lead types; owner kept, a line by
  # "migration"), adds the worker watch's columns; the rollback is refused once it cleared one, else drops the columns
  def test_v17_clears_lead_assignees_and_refuses_a_rollback_that_would_restore_one
    migrate(BEFORE_LEAD_UNASSIGNABLE)
    project("p")
    reg = ->(s, type, agent) do
      @db[:agent_sessions].insert(session: s, socket: "default", project_slug: "p", type_key: type, launcher_key: "x",
                                  agent_name: agent, launched_by: "op", launched_at: 1, needs_lead: 0)
    end
    reg.("p_lead", "lead", "claude-p_lead")
    reg.("p_plain", "plain", "claude-p_plain")
    lead = card("p", "doing", "lead's", assignee: "claude-p_lead", owner_session: "p_lead")
    plain = card("p", "doing", "plain's", assignee: "claude-p_plain", owner_session: "p_plain")
    migrate
    assert_includes @db.schema(:cards, reload: true).map(&:first), :worker_wait_at
    assert_equal [nil, "p_lead"], @db[:cards].where(id: lead).get(%i[assignee owner_session])
    assert_equal "claude-p_plain", @db[:cards].where(id: plain).get(:assignee), "not a lead: kept"
    line = @db[:card_activity].where(card_id: lead).get(%i[author body])
    assert_equal "migration", line[0]
    assert_match(/assignee cleared by the v17 migration: claude-p_lead is a lead/, line[1])
    e = assert_raises(StandardError) { migrate(BEFORE_LEAD_UNASSIGNABLE) }
    assert_match(/step 17 cleared a lead assignee on cards #{lead}: rolling back would restore a lead/, e.message)
    assert_includes @db.schema(:cards, reload: true).map(&:first), :worker_wait_at, "a refused rollback drops nothing"
    @db[:card_activity].where(card_id: lead).delete
    migrate(BEFORE_LEAD_UNASSIGNABLE)
    refute_includes @db.schema(:cards, reload: true).map(&:first), :worker_wait_at
  end

  # v18 adds board_transitions.comment (null = no comment action); the rollback drops it, the transitions kept
  def test_v18_adds_comment_actions_and_the_rollback_drops_it
    migrate(BEFORE_COMMENT_ACTIONS)
    refute_includes @db.schema(:board_transitions, reload: true).map(&:first), :comment
    migrate
    assert_includes @db.schema(:board_transitions, reload: true).map(&:first), :comment
    n = @db[:board_transitions].count
    assert_operator n, :>, 0, "the template's transitions"
    assert_equal [nil], @db[:board_transitions].distinct.select_map(:comment), "no comment action after the step"
    @db[:board_transitions].update(comment: 1)
    migrate(BEFORE_COMMENT_ACTIONS)
    refute_includes @db.schema(:board_transitions, reload: true).map(&:first), :comment
    assert_equal n, @db[:board_transitions].count, "the transitions themselves are kept"
  end

  # v17 then v18 in one upgrade on a live DB, open cards assigned to a worker and to a lead — v18
  # re-runs v17's lead-assignee step with the agent settings' lead types (never an ArgumentError), the worker's card
  # keeps its assignee, the lead's is cleared once (v18 adds no second line)
  def test_v17_then_v18_with_worker_assigned_open_cards
    migrate(BEFORE_LEAD_UNASSIGNABLE)
    project("p")
    %w[lead worker].each do |type|
      @db[:agent_sessions].insert(session: "p_#{type}", socket: "default", project_slug: "p", type_key: type,
                                  launcher_key: "x", agent_name: "#{type}-p", launched_by: "op", launched_at: 1,
                                  needs_lead: 0)
    end
    worker = card("p", "doing", "worker's", assignee: "worker-p", owner_session: "p_worker")
    lead = card("p", "doing", "lead's", assignee: "lead-p", owner_session: "p_lead")
    migrate
    assert_includes @db.schema(:board_transitions, reload: true).map(&:first), :comment
    assert_equal "worker-p", @db[:cards].where(id: worker).get(:assignee), "a worker stays the assignee"
    assert_nil @db[:cards].where(id: lead).get(:assignee)
    assert_equal 1, @db[:card_activity].where(card_id: lead, author: "migration").count, "cleared once"
  end

  # v19 makes every stored way out of a parked column the operator's (the template and each project's board),
  # splits a "*" catch-all, writes nothing on a board that has none, and its rollback leaves the boards as they are
  def test_v19_makes_the_ways_out_of_backlog_the_operators
    migrate(BEFORE_PARKED)
    project("p")
    store.board_of("p") # the project's own rows, from the template
    @db[:board_transitions].where(name: "Prioritise").update(by: "any")
    @db[:board_transitions].where(name: "Move", by: "operator").delete
    @db[:board_transitions].where(name: "Move").update(by: "any", from_keys: JSON.generate("*"))
    @db[:boards].where(project_slug: "").update(updated_by: "op", updated_at: 7)
    migrate
    ["p", ""].each do |slug|
      t = transitions_of(slug)
      assert_equal %w[Prioritise backlog todo operator], t.find { |x| x[0] == "Prioritise" }
      moves = t.select { |x| x[0] == "Move" }
      assert_equal [["Move", %w[todo doing qa human_check ready merged], "*", "any"], ["Move", "backlog", "*", "operator"]],
                   moves
    end
    assert_equal "migration", @db[:boards].where(project_slug: "").get(:updated_by)
    assert_empty store.board_of("p").workflow.from("backlog", actor: :agent), "the stored board loads, no agent way out"
    before = transitions_of("p")
    migrate(BEFORE_PARKED)
    assert_equal before, transitions_of("p"), "the rollback changes nothing"
  end

  # v14 turns each card's prs {role => url} into a list (by / at from its own "PR <role>: <url>" line);
  # the rollback goes back while every card fits {role => url}, and is refused naming the cards that do not
  def test_v14_prs_become_lists_and_roll_back_while_they_fit
    migrate(BEFORE_PR_LISTS)
    enrol_mp_and_eng
    lpr = "https://github.com/o/p_local/pull/5"
    one = card("m/p", "doing", "one", metadata: JSON.generate("x" => 1, "prs" => { "local" => lpr }))
    @db[:card_activity].insert(card_id: one, kind: "update", body: "PR local: #{lpr}", author: "agent-1", created_at: 70)
    old = card_with_legacy_prs
    gone_card = card_with_a_pr_of_a_project_not_enrolled
    migrate
    meta = ->(id) { JSON.parse(@db[:cards].where(id: id).get(:metadata)) }
    assert_equal({ "x" => 1, "prs" => [{ "url" => lpr, "repo" => "o/p_local", "number" => 5, "role" => "local",
                                          "by" => "agent-1", "at" => 70, }], }, meta.(one))
    assert_equal [["local", "https://github.com/o/p_local/pull/7"], ["local", "https://github.com/o/p_local/pull/10"],
                  ["public", "https://github.com/o/eng/pull/2"],], meta.(old)["prs"].map { |e| e.values_at("role", "url") }
    @db[:cards].where(id: old).delete
    assert_the_pr_of_a_project_not_enrolled_was_removed(gone_card, meta)
    @db[:cards].where(id: gone_card).delete
    assert_rollback_refused_with_two_prs_of_one_role(one, meta)
    migrate(BEFORE_PR_LISTS)
    assert_equal({ "x" => 1, "prs" => { "local" => lpr } }, meta.(one))
    migrate
    assert_equal "agent-1", meta.(one)["prs"].first["by"]
  end

  def enrol_mp_and_eng
    project("m/p")
    project("eng")
    @db[:projects].where(slug: "m/p").update(local_mode: "own", local_repo: "https://github.com/o/p_local.git",
                                             public_repo: "https://github.com/o/p.git")
    @db[:projects].where(slug: "eng").update(local_mode: "own", local_repo: "https://github.com/o/eng_local.git",
                                             public_repo: "https://github.com/o/eng.git")
  end

  def card_with_legacy_prs
    # real-world values: text naming two PRs, and a legacy role key mapped by the PR's repo
    card("m/p", "merged", "old", metadata: JSON.generate("prs" => {
      "mirror" => "https://github.com/o/p_local/pull/7 (merged → a476b54) + /pull/10 (merged → dcefc04)",
      "engine" => "https://github.com/o/eng/pull/2",
    }))
  end

  def card_with_a_pr_of_a_project_not_enrolled
    # a `local` PR on a project that is not enrolled, in no role of the card →
    # removed by the migration (logged), never active
    project("plain")
    @db[:projects].where(slug: "plain").update(remote: "https://github.com/o/fleet.git")
    card("plain", "todo", "gone",
                     metadata: JSON.generate("prs" => {
                                               "local" => "https://github.com/o/fleet_local/pull/4",
                                             }))
  end

  def assert_the_pr_of_a_project_not_enrolled_was_removed(gone_card, meta)
    gone = meta.(gone_card)
    why = "v14: o/fleet_local is in no role this project reads (project not enrolled)"
    assert_equal [[], "migration", why],
                 [gone["prs"], gone["prs_removed"][0]["removed_by"], gone["prs_removed"][0]["reason"]]
    assert_equal "PR local removed by the v14 migration: https://github.com/o/fleet_local/pull/4 — " \
                 "v14: o/fleet_local is in no role this project reads (project not enrolled)",
                 @db[:card_activity].where(card_id: gone_card, author: "migration").get(:body)
  end

  def assert_rollback_refused_with_two_prs_of_one_role(one, meta)
    two = card("m/p", "doing", "two", metadata: JSON.generate("prs" => [
      { "url" => "https://github.com/o/p_local/pull/6", "role" => "local" },
      { "url" => "https://github.com/o/eng_local/pull/7", "role" => "local" },
    ]))
    e = assert_raises(StandardError) { migrate(BEFORE_PR_LISTS) }
    assert_match(/cards #{two} hold several PRs of one role or unassigned PRs/, e.message)
    assert_equal "local", meta.(one)["prs"].first["role"], "a refused rollback writes nothing"
    @db[:cards].where(id: two).delete
  end

  # the PR base / draft / mergeable columns, and the CI poller's cached pages (read before it kept those
  # fields) dropped so the next read is a full one; down restores the shape
  def test_pr_flags_add_the_merge_columns_and_drop_the_old_ci_pages
    migrate(BEFORE_PR_FLAGS)
    @db[:gh_pages].insert(url: "ci:/repos/o/r/pulls/1", etag: "e", items: "{}", at: 1)
    @db[:gh_pages].insert(url: "follows:me", etag: "e", items: "[]", at: 1)
    migrate
    assert_equal ["follows:me"], @db[:gh_pages].select_map(:url), "only the CI poller's pages"
    cols = ->(t) { @db.schema(t, reload: true).map(&:first) }
    assert_empty(%i[local_base public_base] - cols.(:projects))
    assert_empty(%i[base merge_state auto_merge] - cols.(:gh_pr_states))
    assert_empty(%i[base draft merge_state auto_merge] - cols.(:gh_pr_checks))
    migrate(BEFORE_PR_FLAGS)
    refute_includes cols.(:projects), :local_base
    refute_includes cols.(:gh_pr_checks), :draft
    refute_includes cols.(:gh_pr_states), :auto_merge
  end

  # a database migrated before writer_sync_seconds: its newest revision gets it at the template's value, other keys
  # kept; down writes a revision without it; a revision that has it (a fresh database) is left alone
  def test_writer_sync_joins_the_runtime_settings_of_a_database_that_lacks_it
    migrate(RUNTIME)
    seeded = JSON.parse(@db[:runtime_settings].reverse(:id).get(:doc))
    assert_equal 30, seeded["writer_sync_seconds"], "a fresh database: the template seeds it"
    migrate
    assert_equal 1, @db[:runtime_settings].count, "nothing written over a revision that has it"
    migrate(RUNTIME)
    assert_equal 2, @db[:runtime_settings].count, "down: a revision without it"
    assert_equal seeded.except("writer_sync_seconds"), JSON.parse(@db[:runtime_settings].reverse(:id).get(:doc))
    old = seeded.except("writer_sync_seconds").merge("scan_interval_seconds" => 90)
    @db[:runtime_settings].insert(doc: JSON.generate(old), author: "op", created_at: 1)
    migrate
    row = @db[:runtime_settings].reverse(:id).first
    assert_equal "migration 20261219429000", row[:author]
    assert_equal old.merge("writer_sync_seconds" => 30), JSON.parse(row[:doc])
    assert_equal Busyyaks::RuntimeSettings::KEYS.keys, JSON.parse(row[:doc]).keys, "keys in order"
    migrate(RUNTIME)
    assert_equal old, JSON.parse(@db[:runtime_settings].reverse(:id).get(:doc)), "down: the key goes again"
  end

  def test_pr_states_keep_the_title
    migrate(20_261_229_675_000)
    @db[:gh_pr_states].insert(repo: "o/p", ref: "pr:9", requested_at: 1, state: "merged")
    @db[:gh_pages].insert(url: "pr:old", etag: "e", items: "{}", at: 1)
    migrate(20_261_230_735_000)
    assert_equal [["merged", nil]], @db[:gh_pr_states].select_map(%i[state title])
    assert_empty @db[:gh_pages].where(url: "pr:old").all, "a page kept without the title is read again"
    migrate(20_261_229_675_000)
    refute_includes @db.schema(:gh_pr_states, reload: true).map(&:first), :title
  end

  # config/db/structure.sql (the schema dump, edited by hand since the services migrate with --no-dump
  # — a table pasted twice once went unnoticed): every table once, the same tables the migrations create, every
  # migration listed once
  def test_the_structure_dump_matches_the_migrations
    sql = File.read(File.expand_path("../../config/db/structure.sql", __dir__))
    tables = sql.scan(/^CREATE TABLE `([a-z_]+)`/).flatten
    assert_equal tables.uniq, tables, "a table created twice"
    files = Dir.children(DIR).grep(/\A\d+_.*\.rb\z/).sort
    listed = sql.scan(/\('(\d+_[a-z0-9_]+\.rb)'\)/).flatten
    assert_equal files, listed.sort, "schema_migrations rows = the migration files"
    db = Hanami.app["db.gateway"].connection
    assert_equal (db.tables.map(&:to_s) - ["schema_migrations"]).sort, (tables - ["schema_migrations"]).sort
  end

  # card 823: the MCP call log's table, with its indexes; the rollback drops it
  def test_the_mcp_call_log_table_is_made_and_dropped
    migrate(IMPLEMENT)
    refute @db.table_exists?(:mcp_calls)
    migrate
    assert @db.table_exists?(:mcp_calls)
    assert_equal %i[id at scope actor method tool card_id project outcome error duration_ms], @db[:mcp_calls].columns
    assert_equal [false, true], @db.schema(:mcp_calls).to_h.values_at(:scope, :actor).map { |c| c[:allow_null] }
    assert_equal [%i[at], %i[card_id], %i[tool at]], @db.indexes(:mcp_calls).values.map { |i| i[:columns] }.sort
    migrate(IMPLEMENT)
    refute @db.table_exists?(:mcp_calls)
  end

  # the agent usage table, its unique key and indexes; the rollback drops it
  def test_the_agent_usage_table_is_made_and_dropped
    migrate(20_261_231_908_000)
    refute @db.table_exists?(:agent_usage)
    migrate
    assert @db.table_exists?(:agent_usage)
    assert_equal %i[id session_id agent_id model at last_at role session socket project_slug type_key card_id column_label
                    input_tokens output_tokens cache_read_tokens cache_write_tokens messages tool_calls],
                 @db[:agent_usage].columns
    nullable = @db.schema(:agent_usage).to_h.transform_values { |c| c[:allow_null] }
    assert_equal [false, false, false, false, false], nullable.values_at(:session_id, :agent_id, :model, :at, :last_at)
    counts = %i[input_tokens output_tokens cache_read_tokens cache_write_tokens messages]
    assert_equal [true] * 5, nullable.values_at(*counts), "an unreadable count is NULL, never 0"
    key = %i[session_id agent_id model at]
    assert_equal [[:at], [:card_id], key], @db.indexes(:agent_usage).values.map { |i| i[:columns] }.sort_by(&:to_s)
    assert(@db.indexes(:agent_usage).values.any? { |i| i[:columns] == key && i[:unique] })
    assert_equal %i[id last_at ok_at generated_at error], @db[:agent_usage_reads].columns
    nullable = @db.schema(:agent_usage_reads).to_h.transform_values { |c| c[:allow_null] }
    assert_equal [false, true, true, true], nullable.values_at(:last_at, :ok_at, :generated_at, :error)
    migrate(20_261_231_908_000)
    refute @db.table_exists?(:agent_usage)
    refute @db.table_exists?(:agent_usage_reads)
  end
end
