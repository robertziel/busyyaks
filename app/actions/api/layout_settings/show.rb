# frozen_string_literal: true

require "busyyaks/layout_settings_api"

module Busyyaks
  module Actions
    module API
      module LayoutSettings
        # GET /api/settings/layout → the current layout revision (card #752, Customize mode), the default and the
        # history (Busyyaks::LayoutSettingsAPI.show)
        class Show < Busyyaks::APIAction
          def handle(_req, res)
            status, body = Busyyaks::LayoutSettingsAPI.show
            json(res, body, status: status)
          end
        end
      end
    end
  end
end
