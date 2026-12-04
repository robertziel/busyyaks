# frozen_string_literal: true

require "busyyaks/setup_api"

module Busyyaks
  module Actions
    module API
      module InstallSettings
        # POST /api/settings/install {step: plan|apply, changes: {KEY: value}, rotate: [KEY], clear: [KEY], plan_id}
        # → the checked plan, or the apply started (the launcher rewrites .env and recreates the stack; card 777)
        class Change < Busyyaks::APIAction
          include KanbanAPI # body(req): the JSON body (a malformed one → 400)

          def handle(req, res)
            refusing(res) { change(body(req), res) }
          end

          def change(doc, res)
            step = doc["step"].to_s
            error!(res, 400, "step must be plan or apply") unless %w[plan apply].include?(step)
            error!(res, 400, "plan_id: check the plan first") if step == "apply" && doc["plan_id"].to_s.empty?
            changes = doc.fetch("changes", {})
            rotate = doc.fetch("rotate", [])
            clear = doc.fetch("clear", [])
            error!(res, 400, "changes must be an object {KEY: value}") unless changes.is_a?(Hash)
            error!(res, 400, "rotate and clear must be lists of keys") unless rotate.is_a?(Array) && clear.is_a?(Array)

            status, body = Busyyaks::SetupAPI.install_settings(step: step, changes: changes, rotate: rotate,
                                                               clear: clear, plan_id: doc["plan_id"]&.to_s)
            json(res, body, status: status)
          end
        end
      end
    end
  end
end
