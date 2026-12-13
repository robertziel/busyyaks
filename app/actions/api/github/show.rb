# frozen_string_literal: true

require "busyyaks/github_network"
require "busyyaks/git_hosts"
require "busyyaks/ci_checks"
require "busyyaks/kanban"

module Busyyaks
  module Actions
    module API
      module Github
        # GET /api/github?hours=24|168|720 — the GitHub network feed (GithubNetwork::Feed, unix timestamps) + its repo and
        # people lists and the dashboard feed rendered server-side by the tl:github renderer (same markup as the report
        # block, every item). `ci_unconfigured` = the enrolled projects' repos no project's workflow ci_required lists,
        # or whose lists conflict (their cards' CI gate is refused until it does; CiChecks.unlisted).
        # `gate_stale` = the cards the operator can Approve whose CI reads fell out of the poll window (card #511,
        # CiChecks.stale_gates) + `ci_window` (seconds).
        class Show < Busyyaks::APIAction
          def handle(req, res)
            hours = Integer(req.params[:hours].to_s, exception: false)
            error!(res, 400, "hours must be a whole number 1..#{GithubNetwork::MAX_HOURS}") unless hours && (1..GithubNetwork::MAX_HOURS).cover?(hours)

            data = GithubNetwork::Data.default
            login = Busyyaks::GitHosts.github_login(data.db)
            # no GitHub connected: the page says so and where to connect it — no feed is made up
            unless login
              return json(res, { github_off: Busyyaks::GitHosts.not_connected,
                                 ci_unconfigured: CiChecks.unlisted(data.db),
                                 gate_stale: Kanban.stale_gates, ci_window: Kanban.ci_window, })
            end

            feed = GithubNetwork::Feed.call(data, login: login, hours: hours)
            d = GithubNetwork::Block.data(feed, max: nil)
            network = ReportBlocks.gh_network(d["network"])
            window = GithubNetwork::Block.window_label(hours)
            json(res, feed.merge(ci_unconfigured: CiChecks.unlisted(data.db),
                                 gate_stale: Kanban.stale_gates, ci_window: Kanban.ci_window, html: {
                                   repos: ReportBlocks.gh_repos_html(d["repos"] || [], network, 0, head: false),
                                   people: ReportBlocks.gh_people_html(d["people"] || [], network, 0, d["follows_since"],
                                                                       head: false),
                                   feed: ReportBlocks.gh_feed_html(d["feed"], network, window, head: false),
                                 }))
          end
        end
      end
    end
  end
end
