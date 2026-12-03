# frozen_string_literal: true

require "busyyaks/project_models_api"

module Busyyaks
  module Actions
    module API
      module ProjectModels
        # GET /api/projects/*slug/models → the models each agent type and subagent runs on that board, global and the
        # project's overrides (Busyyaks::ProjectModelsAPI.show)
        class Show < Busyyaks::APIAction
          def handle(req, res)
            status, body = Busyyaks::ProjectModelsAPI.show(req.params[:slug].to_s)
            json(res, body, status: status)
          end
        end
      end
    end
  end
end
