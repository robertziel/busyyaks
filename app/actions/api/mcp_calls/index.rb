# frozen_string_literal: true

require "busyyaks/mcp_calls_api"

module Busyyaks
  module Actions
    module API
      module McpCalls
        # GET /api/mcp_calls → the MCP call log, newest first (card 823; Busyyaks::McpCallsAPI.list)
        class Index < Busyyaks::APIAction
          def handle(req, res)
            status, body = Busyyaks::McpCallsAPI.list(req.params.to_h.transform_keys(&:to_s),
                                                      db: Hanami.app["db.gateway"].connection)
            json(res, body, status: status)
          end
        end
      end
    end
  end
end
