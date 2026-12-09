# frozen_string_literal: true

# An McpServer on the test's store; a case overrides what it is about (its tokens, sessions, config).
module McpServerCase
  def mcp_server(token: "t" * 40, report_token: "r" * 40, board_token: "b" * 40, config: nil, **)
    Busyyaks::McpServer.new(token: token, report_token: report_token, board_token: board_token,
                            scan_interval: -> { 60 }, call_log: mcp_call_log, store: store, config: config, **)
  end

  def mcp_call_log(db: Hanami.app["db.gateway"].connection, retention_days: 30)
    Busyyaks::McpCallLog.new(db: db, retention_days: retention_days)
  end
end
