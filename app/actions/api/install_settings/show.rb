# frozen_string_literal: true

require "busyyaks/setup_api"

module Busyyaks
  module Actions
    module API
      module InstallSettings
        # GET /api/settings/install → every .env key (a secret only as a hint) + the last apply (card 777)
        class Show < Busyyaks::APIAction
          def handle(_req, res)
            status, body = Busyyaks::SetupAPI.install_settings(step: "show")
            json(res, body, status: status)
          end
        end
      end
    end
  end
end
