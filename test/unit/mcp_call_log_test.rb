# frozen_string_literal: true

require "test_helper"
require "rack/test"
require "busyyaks/mcp_server"

# Card 823: every MCP request answered after auth leaves one mcp_calls row — written before the tool runs, completed
# after — and never holds an argument value, a token, a comment body or a result.
class McpCallLogTest < Minitest::Test
  include DBReset
  include McpServerCase
  include Rack::Test::Methods

  TOKEN = "t" * 40
  BOARD_TOKEN = "b" * 40
  REPORT_TOKEN = "r" * 40
  SECRET = "s3cr3t-argument-value"

  def setup
    super
    @db = Hanami.app["db.gateway"].connection
    @log = mcp_call_log(db: @db)
  end

  def app = @server || mcp_server(token: TOKEN, report_token: REPORT_TOKEN, board_token: BOARD_TOKEN, call_log: @log)

  def rpc(method, params = {}, auth: TOKEN, id: 1)
    header "Authorization", "Bearer #{auth}"
    post "/mcp", JSON.generate(jsonrpc: "2.0", id: id, method: method, params: params), "CONTENT_TYPE" => "application/json"
    JSON.parse(last_response.body)
  end

  def rows = @db[:mcp_calls].order(:id).all

  def test_one_row_per_method_with_scope_and_outcome
    rpc("initialize")
    rpc("ping")
    rpc("tools/list", auth: REPORT_TOKEN)
    rpc("tools/call", { name: "report_components", arguments: {} })
    rpc("no/such")
    assert_equal [%w[initialize operator ok], %w[ping operator ok], %w[tools/list report ok],
                  %w[tools/call operator ok], ["(unknown)", "operator", "rpc_error"],],
                 rows.map { |r| r.values_at(:method, :scope, :outcome) }
    assert_equal [nil, nil, nil, "report_components", nil], rows.map { |r| r[:tool] }
    assert_equal "method_not_found", rows.last[:error]
    assert(rows.all? { |r| r[:actor].nil? && r[:duration_ms] })
  end

  def test_a_batch_and_a_parse_error_are_logged_as_rpc_errors
    header "Authorization", "Bearer #{TOKEN}"
    post "/mcp", "[]", "CONTENT_TYPE" => "application/json"
    assert_equal 200, last_response.status
    post "/mcp", "{nope", "CONTENT_TYPE" => "application/json"
    assert_equal 400, last_response.status
    assert_equal [["(batch)", "operator", "rpc_error", "batch_not_supported", nil],
                  ["(parse error)", "operator", "rpc_error", "parse_error", nil],],
                 rows.map { |r| r.values_at(:method, :scope, :outcome, :error, :tool) }
    assert(rows.all? { |r| r[:duration_ms] })
  end

  def test_params_that_are_not_objects_are_invalid_params_and_logged
    [["tools/call", "text"], ["tools/call", [1]], ["tools/call", { name: "whats_new", arguments: [1] }],
     ["tools/call", { name: "whats_new", arguments: "x" }],].each do |method, params|
      body = rpc(method, params)
      assert_equal [-32_602, "invalid params"], body["error"].values_at("code", "message")
      assert_equal 200, last_response.status
    end
    assert_equal [["tools/call", "rpc_error", "invalid_params"]] * 4, rows.map { |r| r.values_at(:method, :outcome, :error) }
    assert_equal %w[(unknown) (unknown) whats_new whats_new], rows.map { |r| r[:tool] }
  end

  def test_a_notification_and_a_refused_bearer_leave_no_row
    header "Authorization", "Bearer #{TOKEN}"
    post "/mcp", JSON.generate(jsonrpc: "2.0", method: "notifications/initialized"), "CONTENT_TYPE" => "application/json"
    header "Authorization", "Bearer wrong"
    post "/mcp", JSON.generate(jsonrpc: "2.0", id: 1, method: "ping"), "CONTENT_TYPE" => "application/json"
    assert_equal 401, last_response.status
    assert_empty rows
  end

  def track(slug)
    store.upsert_project(slug: slug, path: "/#{slug}", remote: nil, branch: "main", own: true, last_commit_at: 1,
                         commits_window: 0, mine_window: 0, dirty: 0, unpushed: nil, scanned_at: 1)
  end

  def test_tool_errors_and_scope_refusals
    track("p")
    rpc("tools/call", { name: "get_report", arguments: {} })
    rpc("tools/call", { name: "kanban_board", arguments: { project: "p" } })
    rpc("tools/call", { name: "add_note", arguments: { project: "p", body: SECRET } }, auth: REPORT_TOKEN)
    assert_equal %w[tool_error refused refused], rows.map { |r| r[:outcome] }
    assert_equal [nil, "p", "p"], rows.map { |r| r[:project] }
    assert_equal %w[KeyError Busyyaks::McpServer::ScopeRefused Busyyaks::McpServer::ScopeRefused],
                 rows.map { |r| r[:error] }
  end

  # a client-chosen string is stored only when the server knows it
  def test_unknown_method_tool_and_project_are_not_stored
    track("p")
    rpc("zz-secret-823/x")
    rpc("tools/call", { name: "zz-secret-823", arguments: { project: "zz-secret-823" } })
    rpc("tools/call", { name: "project", arguments: { slug: "p", project: "p" } })
    rpc("tools/call", { name: "kanban_card", arguments: { id: 1 } }, auth: BOARD_TOKEN)
    assert_equal [["(unknown)", nil, nil], ["tools/call", "(unknown)", nil], ["tools/call", "project", "p"],
                  ["tools/call", "kanban_card", nil],], rows.map { |r| r.values_at(:method, :tool, :project) }
    refute_includes rows.flat_map(&:values).map(&:to_s).join(" "), "zz-secret-823"
  end

  def test_a_card_id_beyond_int4_is_logged_as_nil_and_the_call_runs
    ran = false
    server = mcp_server(token: TOKEN, report_token: REPORT_TOKEN, board_token: BOARD_TOKEN, call_log: @log)
    server.stub(:call_tool, ->(*) { (ran = true) && "ok" }) do
      @server = server
      [2**31, 2**31 - 1, 0, -1].each { |id|
 rpc("tools/call", { name: "kanban_card", arguments: { id: id } }, auth: BOARD_TOKEN) }
    end
    assert ran
    assert_equal [nil, 2**31 - 1, nil, nil], rows.map { |r| r[:card_id] }
  end

  # a tool that raises what the server does not rescue: the row is completed as tool_error with the class, and the
  # exception goes on as it did before the log
  def test_an_uncaught_exception_completes_the_row_and_propagates
    @server = mcp_server(token: TOKEN, report_token: REPORT_TOKEN, board_token: BOARD_TOKEN, call_log: @log)
    ticks = [5.0, 5.5].each
    @server.stub(:call_tool, ->(*) { raise "zz-secret-823" }) do
      Busyyaks::Clock.stub(:monotonic, -> { ticks.next }) do
        raised = assert_raises(RuntimeError) { rpc("tools/call", { name: "whats_new", arguments: {} }) }
        assert_equal "zz-secret-823", raised.message
      end
    end
    assert_equal [["tool_error", "RuntimeError", 500]], rows.map { |r| r.values_at(:outcome, :error, :duration_ms) }
  end

  def test_the_configured_retention_reaches_the_log
    log = Busyyaks::McpCallLog.from_config(@db, Struct.new(:mcp_calls_retention_days).new(2))
    @db[:mcp_calls].insert(at: Busyyaks::Clock.epoch - (3 * 86_400), scope: "operator", method: "ping", outcome: "ok")
    @db[:mcp_calls].insert(at: Busyyaks::Clock.epoch - 86_400, scope: "operator", method: "ping", outcome: "ok")
    log.record(scope: :operator, msg: { "method" => "ping" }, board: false, errors: StringIO.new,
               known: ->(*) { true }) { [{}, "ok", nil] }
    assert_equal 2, rows.length, "the 3-day row is past a 2-day retention, the 1-day row is not"
  end

  def test_duration_comes_from_the_monotonic_clock
    ticks = [10.0, 10.25].each
    Busyyaks::Clock.stub(:monotonic, -> { ticks.next }) { rpc("ping") }
    assert_equal [250], rows.map { |r| r[:duration_ms] }
  end

  def test_no_argument_value_token_or_result_is_stored
    rpc("tools/call", { name: "add_note", arguments: { project: "p", body: SECRET, token: SECRET, id: "x#{SECRET}" } })
    rpc("tools/call", { name: "kanban_comment", arguments: { id: 7, body: SECRET, project: "q" } }, auth: BOARD_TOKEN)
    refute_includes rows.flat_map(&:values).map(&:to_s).join(" "), SECRET
    refute_includes rows.flat_map(&:values).map(&:to_s).join(" "), TOKEN
  end

  def test_card_id_and_project_extraction
    track("p")
    rpc("tools/call", { name: "kanban_card", arguments: { id: 7, project: "p" } }, auth: BOARD_TOKEN)
    rpc("tools/call", { name: "kanban_card", arguments: { id: "7", project: "p" * 101 } }, auth: BOARD_TOKEN)
    rpc("tools/call", { name: "get_report", arguments: { id: 9, project: 5 } })
    @log.record(scope: :board, msg: { "method" => "tools/call", "params" => { "name" => "kanban_card", "arguments" => "x" } },
                board: true, errors: StringIO.new, known: ->(*) { true }) { [{}, "ok", nil] }
    assert_equal [[7, "p"], [nil, nil], [nil, nil], [nil, nil]], rows.map { |r| r.values_at(:card_id, :project) }
  end

  # a db whose mcp_calls table fails at one step: :insert, :update (completing a row) or :prune
  class FlakyDB
    Boom = Struct.new(:fail) do
      def update(*) = raise(Sequel::DatabaseError, "boom")
      def delete(*) = raise(Sequel::DatabaseError, "boom")
    end

    class Table < SimpleDelegator
      def initialize(dataset, fail_on)
        super(dataset)
        @fail_on = fail_on
      end

      def insert(row) = @fail_on == :insert ? raise(Sequel::DatabaseError, "boom") : __getobj__.insert(row)

      def where(cond)
        fails = cond.is_a?(Hash) ? @fail_on == :update : @fail_on == :prune
        fails ? Boom.new : __getobj__.where(cond)
      end
    end

    def initialize(real, fail_on)
      @real = real
      @fail_on = fail_on
    end

    def [](table) = Table.new(@real[table], @fail_on)
  end

  def flaky(step) = (@server = mcp_server(token: TOKEN, report_token: REPORT_TOKEN, board_token: BOARD_TOKEN,
                                         call_log: Busyyaks::McpCallLog.new(db: FlakyDB.new(@db, step), retention_days: 30)))

  def test_a_failing_insert_stops_the_tool_and_answers_internal_error
    ran = false
    flaky(:insert).stub(:call_tool, ->(*) { ran = true }) do
      body = rpc("tools/call", { name: "add_note", arguments: { body: SECRET } })
      assert_equal [-32_603, "call log write failed: Sequel::DatabaseError"], body["error"].values_at("code", "message")
    end
    refute ran, "the tool must not run unrecorded"
    refute_includes last_response.body, SECRET
    assert_empty rows
  end

  # the ping's response and what the server wrote on rack.errors, with the log failing at `step`
  def ping_failing_at(step)
    errors = StringIO.new
    flaky(step)
    header "Authorization", "Bearer #{TOKEN}"
    post "/mcp", JSON.generate(jsonrpc: "2.0", id: 1, method: "ping"), "CONTENT_TYPE" => "application/json",
                 "rack.errors" => errors
    [JSON.parse(last_response.body), errors.string]
  end

  def test_a_failing_completion_still_answers_the_real_result_with_a_line_on_the_error_stream
    body, line = ping_failing_at(:update)
    assert_equal({ "jsonrpc" => "2.0", "id" => 1, "result" => {} }, body)
    assert_equal %w[started], rows.map { |r| r[:outcome] }
    assert_match(/\A\S+Z mcp call log complete failed: row #{rows[0][:id]} Sequel::DatabaseError\n\z/, line)
  end

  def test_a_failing_prune_still_answers_the_real_result_with_a_line_on_the_error_stream
    body, line = ping_failing_at(:prune)
    assert_equal({}, body["result"])
    assert_equal %w[ok], rows.map { |r| r[:outcome] }
    assert_match(/\A\S+Z mcp call log prune failed: row #{rows[0][:id]} Sequel::DatabaseError\n\z/, line)
  end

  def test_no_column_holds_an_argument_value_in_an_error
    value = "zz-secret-823"
    rpc("tools/call", { name: "project", arguments: { slug: value } })
    rpc("tools/call", { name: "whats_new", arguments: { date: value } })
    rpc("tools/call", { name: "daily_facts", arguments: { hours: value, series: value } })
    rpc("tools/call", { name: "kanban_card", arguments: { id: value } }, auth: BOARD_TOKEN)
    rpc("tools/call", { name: "add_note", arguments: { body: value } }, auth: REPORT_TOKEN)
    assert_equal 5, rows.length
    assert_equal %w[refused], rows.last(1).map { |r| r[:outcome] }
    refute_includes rows.flat_map(&:values).map(&:to_s).join(" "), value
    assert(rows.all? { |r| r[:error].match?(/\A[A-Z]\w*(::\w+)*\z/) }, rows.map { |r| r[:error] }.inspect)
  end

  def test_prune_deletes_only_rows_past_retention_and_runs_at_most_hourly
    now = 1_800_000_000
    old = { scope: "operator", method: "ping", outcome: "ok" }
    @db[:mcp_calls].insert(old.merge(at: now - (31 * 86_400)))
    @db[:mcp_calls].insert(old.merge(at: now - (29 * 86_400)))
    Busyyaks::Clock.stub(:epoch, now) do
      Busyyaks::Clock.stub(:monotonic, 100.0) { rpc("ping") }
      assert_equal [now - (29 * 86_400), now], rows.map { |r| r[:at] }
      @db[:mcp_calls].insert(old.merge(at: now - (40 * 86_400)))
      Busyyaks::Clock.stub(:monotonic, 100.0 + 3599) { rpc("ping") }
      assert_equal 4, rows.length, "within the hour: no prune"
      Busyyaks::Clock.stub(:monotonic, 100.0 + 3600) { rpc("ping") }
      assert_equal 4, rows.length, "past the hour: the 40-day row goes, the new one stays"
      refute_includes rows.map { |r| r[:at] }, now - (40 * 86_400)
    end
  end
end
