# frozen_string_literal: true

require "busyyaks/agent_usage_summary"
require "busyyaks/config"

module Busyyaks
  module Actions
    module API
      module Usage
        # GET /api/usage/summary → what the agents spent in a window, grouped (Busyyaks::AgentUsageSummary.summary)
        class Summary < Busyyaks::APIAction
          def handle(req, res)
            status, body = Busyyaks::AgentUsageSummary.summary(
              req.params.to_h.transform_keys(&:to_s), db: Hanami.app["db.gateway"].connection,
                                                      retention_days: Busyyaks::Config.load.usage_retention_days
            )
            json(res, body, status: status)
          end
        end
      end
    end
  end
end
