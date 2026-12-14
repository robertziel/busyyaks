# frozen_string_literal: true

require "busyyaks/kanban_api"

module Busyyaks
  module Actions
    module API
      module Cards
        # POST /api/cards/:id/acknowledge {acknowledged: true|false} → {card, activity} — the operator's Acknowledge of
        # a gate wait (card #907)
        class Acknowledge < Busyyaks::Action
          include KanbanAPI

          def handle(req, res)
            refusing(res) { answer(res, api(req).acknowledge(id(req), body(req), by: req.session[:email])) }
          end
        end
      end
    end
  end
end
