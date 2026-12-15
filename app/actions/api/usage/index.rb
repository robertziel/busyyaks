# frozen_string_literal: true

require "busyyaks/agent_usage_api"

module Busyyaks
  module Actions
    module API
      module Usage
        # GET /api/usage → the agents' activity, newest first (Busyyaks::AgentUsageAPI.list)
        class Index < Busyyaks::APIAction
          def handle(req, res)
            status, body = Busyyaks::AgentUsageAPI.list(req.params.to_h.transform_keys(&:to_s),
                                                        db: Hanami.app["db.gateway"].connection)
            json(res, body, status: status)
          end
        end
      end
    end
  end
end
