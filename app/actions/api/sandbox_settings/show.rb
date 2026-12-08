# frozen_string_literal: true

require "busyyaks/setup_api"

module Busyyaks
  module Actions
    module API
      module SandboxSettings
        # GET /api/settings/sandbox → launch.sandbox as the launcher runs it, what the file holds, the last check and
        # enable (the /hello step and Settings → Agents & launchers)
        class Show < Busyyaks::APIAction
          def handle(_req, res)
            status, body = Busyyaks::SetupAPI.sandbox(step: "status")
            json(res, body, status: status)
          end
        end
      end
    end
  end
end
