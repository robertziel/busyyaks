# frozen_string_literal: true

require "busyyaks/kanban_api"
require "busyyaks/git_hosts_api"

module Busyyaks
  module Actions
    module API
      module Cards
        # GET /api/cards/:id/pr?url=<PR URL> → {url, repo, number, title, body_html, state, head, base, branch, additions,
        # deletions, files_total, files: [{path, previous, status, additions, deletions, patch}]} — a PR ASSIGNED to the
        # card, read now through the github service (card 735). 404 no card / not its PR · 422 · 503 · 504
        class Pr < Busyyaks::Action
          include KanbanAPI

          def handle(req, res)
            refusing(res) { answer(res, read(id(req), req.params[:url].to_s, req.session[:email].to_s)) }
          end

          private

          def read(id, url, by)
            n = Integer(id, 10, exception: false)
            card = n && kanban.card(n)
            return [404, { error: "no card #{id}" }] unless card

            pr = PrStates.assigned(card).find { |p| p[:url] == url }
            return [404, { error: "#{url} is not a PR assigned to card #{id}" }] unless pr

            status, out = GitHostsAPI.relay { Busyyaks::GitHosts::Client.pr_diff(pr[:repo], pr[:number], by: by) }
            status == 200 ? [200, shown(pr, out)] : [status, out]
          rescue PrStates::Invalid => e
            [422, { error: e.message }]
          end

          def shown(pull, out)
            body = out["body"].to_s
            out.except("body").merge(pull.slice(:url, :repo, :number),
                                     body_html: body.strip.empty? ? nil : Busyyaks::Markdown.card(body))
          end
        end
      end
    end
  end
end
