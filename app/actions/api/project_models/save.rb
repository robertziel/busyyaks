# frozen_string_literal: true

require "busyyaks/project_models_api"
require "busyyaks/kanban_api"

module Busyyaks
  module Actions
    module API
      module ProjectModels
        # POST /api/projects/*slug/models {base, doc} → a new overrides revision (200), 404, 409 when base is not the
        # newest, 422 refused (Busyyaks::ProjectModelsAPI.save)
        class Save < Busyyaks::APIAction
          include KanbanAPI # body(req): the JSON body (a malformed one → 422)

          def handle(req, res)
            refusing(res) do
              status, out = Busyyaks::ProjectModelsAPI.save(req.params[:slug].to_s, body(req), by: req.session[:email].to_s)
              json(res, out, status: status)
            end
          end
        end
      end
    end
  end
end
