# frozen_string_literal: true

require "test_helper"
require "rack/test"

# Card 823: GET /api/mcp_calls/summary — the call log's window in figures: counts by outcome and scope, nearest-rank
# percentiles, the per-tool table. On both databases (the percentiles are computed in Ruby).
class McpCallsSummaryTest < Minitest::Test
  include DBReset
  include Rack::Test::Methods
  include HanamiApp
  include SignIn

  NOW = 1_800_000_000

  def setup
    super
    @db = Hanami.app["db.gateway"].connection
    sign_in
  end

  def row(age_h, scope: "operator", tool: nil, outcome: "ok", ms: nil)
    @db[:mcp_calls].insert(at: NOW - (age_h * 3600) + 1, scope: scope, method: tool ? "tools/call" : "ping", tool: tool,
                           outcome: outcome, duration_ms: ms)
  end

  def summary(query = "")
    Busyyaks::Clock.stub(:epoch, NOW) do
      get "/api/mcp_calls/summary#{query}", {}, "HTTP_ACCEPT" => "application/json"
    end
    [last_response.status, JSON.parse(last_response.body)]
  end

  def test_an_empty_log_is_real_zeros_and_unknown_durations
    status, body = summary
    assert_equal 200, status
    assert_equal [24, 0, 30, nil, nil, nil, []], body.values_at("hours", "total", "retention_days", "p50_ms", "p95_ms",
                                                                 "slowest_ms", "tools")
    assert_equal({ "ok" => 0, "tool_error" => 0, "refused" => 0, "rpc_error" => 0, "started" => 0 }, body["by_outcome"])
    assert_equal({ "operator" => 0, "board" => 0, "report" => 0 }, body["by_scope"])
    assert_equal NOW - (24 * 3600), body["since"]
  end

  def test_counts_percentiles_and_the_per_tool_table_over_the_window
    (1..20).each { |ms| row(1, tool: "whats_new", ms: ms * 10) }
    row(2, tool: "whats_new", outcome: "tool_error", ms: 500)
    row(2, scope: "board", tool: "kanban_card", outcome: "refused", ms: 5)
    row(3, tool: "kanban_card", outcome: "rpc_error")
    row(3, scope: "report")
    row(30) # outside 24 h
    _, body = summary
    assert_equal 24, body["total"]
    assert_equal({ "ok" => 21, "tool_error" => 1, "refused" => 1, "rpc_error" => 1, "started" => 0 }, body["by_outcome"])
    assert_equal({ "operator" => 22, "board" => 1, "report" => 1 }, body["by_scope"])
    assert_equal [100, 200, 500], body.values_at("p50_ms", "p95_ms", "slowest_ms")
    assert_equal [["whats_new", 21, 1, 110, 200], ["kanban_card", 2, 1, 5, 5]],
                 body["tools"].map { |t| t.values_at("tool", "calls", "errors", "p50_ms", "p95_ms") }
    _, week = summary("?hours=168")
    assert_equal 25, week["total"]
  end

  # a page's rows and its figures agree: a tool's feed (same window) is as long as its per-tool `calls`
  def test_a_tools_feed_rows_equal_its_calls_in_the_window
    3.times { row(1, tool: "whats_new", ms: 5) }
    row(2, tool: "whats_new", outcome: "tool_error")
    row(30, tool: "whats_new")
    _, body = summary("?hours=24")
    calls = body["tools"].find { |t| t["tool"] == "whats_new" }["calls"]
    Busyyaks::Clock.stub(:epoch, NOW) do
      get "/api/mcp_calls?tool=whats_new&hours=24", {}, "HTTP_ACCEPT" => "application/json"
    end
    assert_equal [4, 4], [calls, JSON.parse(last_response.body)["calls"].length]
  end

  def test_a_bad_window_is_a_400
    %w[hours=0 hours=721 hours=x hours=1.5].each do |q|
      status, body = summary("?#{q}")
      assert_equal 400, status, q
      assert_kind_of String, body["error"]
    end
  end

  def test_signed_out_is_refused
    clear_cookies
    status, body = summary
    assert_equal [401, "not signed in"], [status, body["error"]]
  end
end
