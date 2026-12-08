# frozen_string_literal: true

require "busyyaks/setup_api"

module Busyyaks
  module Actions
    module API
      module SandboxSettings
        # POST /api/settings/sandbox {step: check|install_profile|enable, sandbox: {incus_project, profile},
        # plan_id} → the host checks, the profile installed, or the sandbox turned on (the launcher then restarts on it).
        # There is no step that turns it off: that widens what an agent reaches — host-only (config/busyyaks.yml).
        class Change < Busyyaks::APIAction
          include KanbanAPI # body(req): the JSON body (a malformed one → 400)

          STEPS = %w[check install_profile enable].freeze

          def handle(req, res)
            refusing(res) { change(body(req), res) }
          end

          def change(doc, res)
            step = doc["step"].to_s
            unless STEPS.include?(step)
              error!(res, 400, "step must be #{STEPS.join(', ')} — turning the sandbox off is host-only")
            end
            error!(res, 400, "sandbox must be an object {incus_project, profile}") unless doc["sandbox"].is_a?(Hash)
            error!(res, 400, "plan_id: check first") if step == "enable" && doc["plan_id"].to_s.empty?

            status, body = Busyyaks::SetupAPI.sandbox(step: step, sandbox: doc["sandbox"], plan_id: doc["plan_id"]&.to_s)
            json(res, body, status: status)
          end
        end
      end
    end
  end
end
