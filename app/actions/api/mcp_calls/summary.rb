# frozen_string_literal: true

require "busyyaks/mcp_calls_summary"
require "busyyaks/config"

module Busyyaks
  module Actions
    module API
      module McpCalls
        # GET /api/mcp_calls/summary → what the MCP call log holds for the last `hours` (card 823;
        # Busyyaks::McpCallsSummary.summary)
        class Summary < Busyyaks::APIAction
          def handle(req, res)
            status, body = Busyyaks::McpCallsSummary.summary(
              req.params.to_h.transform_keys(&:to_s), db: Hanami.app["db.gateway"].connection,
                                                      retention_days: Busyyaks::Config.load.mcp_calls_retention_days
            )
            json(res, body, status: status)
          end
        end
      end
    end
  end
end
