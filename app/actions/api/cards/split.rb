# frozen_string_literal: true

require "busyyaks/kanban_api"

module Busyyaks
  module Actions
    module API
      module Cards
        # POST /api/cards/:id/split {branch} → {project, state, branch, card} — the operator splits a card into a sub-board
        #
        class Split < Busyyaks::Action
          include KanbanAPI

          def handle(req, res)
            refusing(res) { answer(res, api(req).split(id(req), body(req), by: req.session[:email])) }
          end
        end
      end
    end
  end
end
