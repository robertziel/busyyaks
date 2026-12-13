# frozen_string_literal: true

require "busyyaks/git_hosts_api"

module Busyyaks
  module Actions
    module API
      module GitHosts
        # DELETE /api/settings/git-hosts/:provider → that provider off, the others stay (200 {connections}), 422 unknown
        # provider, 503 github service down, 504
        class Disconnect < Busyyaks::APIAction
          def handle(req, res)
            status, out = Busyyaks::GitHostsAPI.disconnect(req.params[:provider].to_s, by: req.session[:email].to_s)
            json(res, out, status: status)
          end
        end
      end
    end
  end
end
