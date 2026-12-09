# frozen_string_literal: true

require "test_helper"
require "rack/test"

# Card 823: GET /api/mcp_calls — the MCP call log, newest first, filtered, paged by an id cursor.
class McpCallsApiTest < Minitest::Test
  include DBReset
  include Rack::Test::Methods
  include HanamiApp
  include SignIn

  def setup
    super
    @db = Hanami.app["db.gateway"].connection
    @ids = [
      row("operator", "tools/call", "whats_new", nil, "ok"),
      row("board", "tools/call", "kanban_card", 7, "ok"),
      row("board", "tools/call", "kanban_move", 7, "refused"),
      row("report", "tools/list", nil, nil, "ok"),
      row("operator", "ping", nil, nil, "ok"),
    ]
  end

  def row(scope, method, tool, card, outcome)
    @db[:mcp_calls].insert(at: 1_800_000_000, scope: scope, method: method, tool: tool, card_id: card, outcome: outcome)
  end

  def call(query = "")
    sign_in unless @signed_in
    @signed_in = true
    get "/api/mcp_calls#{query}", {}, "HTTP_ACCEPT" => "application/json"
    [last_response.status, JSON.parse(last_response.body)]
  end

  def test_lists_newest_first_with_every_column
    status, body = call
    assert_equal 200, status
    assert_equal @ids.reverse, body["calls"].map { |c| c["id"] }
    assert_nil body["next_before"]
    assert_equal %w[id at scope actor method tool card_id project outcome error duration_ms], body["calls"].first.keys
  end

  def test_filters
    assert_equal [@ids[2], @ids[1]], call("?scope=board")[1]["calls"].map { |c| c["id"] }
    assert_equal [@ids[2]], call("?tool=kanban_move")[1]["calls"].map { |c| c["id"] }
    assert_equal [@ids[2], @ids[1]], call("?card=7")[1]["calls"].map { |c| c["id"] }
    assert_equal [@ids[2]], call("?outcome=refused")[1]["calls"].map { |c| c["id"] }
    assert_equal [@ids[1]], call("?scope=board&outcome=ok")[1]["calls"].map { |c| c["id"] }
  end

  def test_cursor_and_limit
    _, page = call("?limit=2")
    assert_equal [@ids[4], @ids[3]], page["calls"].map { |c| c["id"] }
    assert_equal @ids[3], page["next_before"]
    _, page = call("?limit=2&before=#{page['next_before']}")
    assert_equal [@ids[2], @ids[1]], page["calls"].map { |c| c["id"] }
    _, page = call("?limit=2&before=#{page['next_before']}")
    assert_equal [@ids[0]], page["calls"].map { |c| c["id"] }
    assert_nil page["next_before"]
  end

  def test_hours_is_a_window_and_absent_is_no_window
    now = 1_800_000_000
    @db[:mcp_calls].delete
    old = row("operator", "ping", nil, nil, "ok")
    @db[:mcp_calls].where(id: old).update(at: now - (3 * 3600))
    fresh = row("operator", "ping", nil, nil, "ok")
    @db[:mcp_calls].where(id: fresh).update(at: now - 60)
    call("?limit=1") # signs in outside the stubbed clock
    Busyyaks::Clock.stub(:epoch, now) do
      assert_equal [fresh], call("?hours=1")[1]["calls"].map { |c| c["id"] }
      assert_equal [fresh, old], call("?hours=4")[1]["calls"].map { |c| c["id"] }
      assert_equal [fresh, old], call("")[1]["calls"].map { |c| c["id"] }
      assert_equal [fresh], call("?hours=3&limit=1")[1]["calls"].map { |c| c["id"] }
    end
  end

  def test_a_bad_value_is_a_400
    %w[hours=0 hours=721 hours=x hours=1.5 limit=0 limit=101 limit=x limit=-1 card=0 card=a before=0 before=1.5
       scope=root outcome=maybe tool=].each do |q|
      status, body = call("?#{q}")
      assert_equal 400, status, q
      assert_kind_of String, body["error"]
    end
  end

  def test_signed_out_is_refused
    get "/api/mcp_calls", {}, "HTTP_ACCEPT" => "application/json"
    assert_equal [401, "not signed in"], [last_response.status, JSON.parse(last_response.body)["error"]]
  end
end
