# frozen_string_literal: true

# mcp_calls: one row per request the MCP server answered after auth (card 823) — which bearer scope (operator | board |
# report), which method / tool, the outcome and the duration. NEVER an argument value, a token, a comment body or a
# result text or error message. `actor` is filled in phase 2 (per-session tokens: the session token's
# id); nil until then. `outcome`:
# started (written before the tool runs; one that stays is a call whose record was never completed) | ok | tool_error |
# refused | rpc_error. Pruned by the server past mcp_calls.retention_days.
# down: the table goes.
ROM::SQL.migration do
  up do
    create_table(:mcp_calls) do
      primary_key :id
      Integer :at, null: false # epoch seconds, when the request arrived
      String :scope, null: false
      String :actor
      String :method, null: false
      String :tool
      Integer :card_id
      String :project
      String :outcome, null: false
      String :error # the error KIND only: an exception class name or method_not_found, never a message
      Integer :duration_ms
      index :at
      index %i[tool at]
      index :card_id
    end
  end

  down do
    drop_table(:mcp_calls)
  end
end
