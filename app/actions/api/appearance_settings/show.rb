# frozen_string_literal: true

require "busyyaks/appearance_settings_api"

module Busyyaks
  module Actions
    module API
      module AppearanceSettings
        # GET /api/settings/appearance → the current Appearance revision (card #752), the skins and the history
        # (Busyyaks::AppearanceSettingsAPI.show)
        class Show < Busyyaks::APIAction
          def handle(_req, res)
            status, body = Busyyaks::AppearanceSettingsAPI.show
            json(res, body, status: status)
          end
        end
      end
    end
  end
end
