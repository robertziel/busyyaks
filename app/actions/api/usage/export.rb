# frozen_string_literal: true

require "busyyaks/usage_export"

module Busyyaks
  module Actions
    module API
      module Usage
        # GET /api/usage/export → the usage figures as a csv, xlsx or json file (Busyyaks::UsageExport.export);
        # a refusal stays JSON {error}
        class Export < Busyyaks::APIAction
          def handle(req, res)
            status, body = Busyyaks::UsageExport.export(req.params.to_h.transform_keys(&:to_s),
                                                        db: Hanami.app["db.gateway"].connection)
            return json(res, body, status: status) unless status == 200

            attach(res, body)
          end

          private

          def attach(res, file)
            res.status = 200
            res.headers["Content-Type"] = file[:type]
            res.headers["Content-Disposition"] = %(attachment; filename="#{file[:filename]}")
            res.headers["Cache-Control"] = "no-store"
            res.headers["X-Content-Type-Options"] = "nosniff"
            res.body = file[:data]
          end
        end
      end
    end
  end
end
