# frozen_string_literal: true

require "busyyaks/kanban_api"

module Busyyaks
  module Actions
    module API
      module Cards
        # POST /api/cards/:id/hold {on_hold: true|false, also?: [card ids]} → {card, activity, chain} — the operator's On hold
        # `also` = the cards of the card's chain held / released with it in one transaction (card #928); the body
        # goes to the engine's Api#hold unchanged, which refuses an unknown field or a non-list `also` (422)
        class Hold < Busyyaks::Action
          include KanbanAPI

          def handle(req, res)
            refusing(res) { answer(res, api(req).hold(id(req), body(req), by: req.session[:email])) }
          end
        end
      end
    end
  end
end
