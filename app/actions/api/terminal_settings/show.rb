# frozen_string_literal: true

require "busyyaks/terminal_settings_api"

module Busyyaks
  module Actions
    module API
      module TerminalSettings
        # GET /api/settings/terminal → the current session links revision (card #777; none saved yet: revision and doc
        # null), its keys and the history (Busyyaks::TerminalSettingsAPI.show)
        class Show < Busyyaks::APIAction
          def handle(_req, res)
            status, body = Busyyaks::TerminalSettingsAPI.show
            json(res, body, status: status)
          end
        end
      end
    end
  end
end
