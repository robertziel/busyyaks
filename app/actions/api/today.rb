# frozen_string_literal: true

require "busyyaks/clock"
require "busyyaks/git_hosts"

module Busyyaks
  module Actions
    module API
      # GET /api/today — the home page's data: stat tiles, year graph counts, today's reports (rendered), today's
      # commits, 7-day activity, per-day figures over the scan window + the operator's merged PRs from GitHub
      # (DailyStats, GithubPrs), the repos active in 7 days as a tree, launch state.
      class Today < Busyyaks::APIAction
        def handle(_req, res)
          now = Busyyaks::Clock.now
          today = now.to_date.iso8601
          midnight = day_start(now)
          week = now.to_i - (7 * 86_400)
          projects = store.projects
          state = launch_state
          reports = reports_json(today)
          window_days = Config.load.window_days
          from = day_start(now.to_date - (window_days - 1)) # the scanner keeps window_days × 24 h: that whole local day
          window = store.commits(since: from, limit: 1_000_000)
          login, prs, pr_status, prs_since = merged_prs(from)
          prs_today = prs_since && prs_since <= now.to_date ? prs.count { |p| p[:merged_at] >= midnight } : nil
          active_projects = projects.select { |p| p[:last_commit_at].to_i >= week }
          json(res, {
                 today: today,
                 stats: stats(projects, active_projects, store.activity_since(midnight), prs_today),
                 days: Busyyaks::DailyStats.days(window, prs, today: now.to_date, days: window_days, prs_since: prs_since),
                 merged_prs: prs_json(prs.first(60), github_slugs(projects)),
                 merged_prs_total: prs.size,
                 pr_status: pr_status,
                 github_off: login ? nil : Busyyaks::GitHosts.not_connected,
                 scan: scan_json(store.last_scan),
                 **year_json,
                 **reports,
                 today_commits: commits_json(midnight, projects),
                 week_activity: store.activity_since(week).first(14),
                 active_tree: Busyyaks::API.tree(Busyyaks::Tree.build(active_projects), state[:sessions]),
                 projects_total: projects.size,
                 **launch_json(state),
               })
        end

        private

        def day_start(day) = Time.new(day.year, day.month, day.day).to_i

        # → [login, merged PRs, the read's status, the first day they are complete from]
        # login nil: no GitHub connected — said, never 0 PRs
        def merged_prs(from)
          gh_db = Busyyaks::GithubNetwork::Data.default.db
          login = Busyyaks::GitHosts.github_login(gh_db)
          prs, status = login ? Busyyaks::GithubPrs.read(gh_db, login: login, from: from) : [[], nil]
          [login, prs, status, status && status[:since] && Date.iso8601(status[:since])]
        end

        # owner/repo on GitHub → the project's slug
        def github_slugs(projects)
          projects.each_with_object({}) do |p, h|
            [p[:pr_remote], p[:remote]].each do |r|
              (u = Busyyaks::Github.repo_url(r)) && (h[u.delete_prefix("https://github.com/")] ||= p[:slug])
            end
          end
        end

        def stats(projects, active, today_activity, prs_today)
          { repos: projects.size, active7: active.size, commits_today: today_activity.sum { |r| r[:commits] },
            dirty: projects.count { |p| p[:dirty].positive? },
            unpushed: projects.count { |p| p[:unpushed].to_i.positive? }, prs_today: prs_today, }
        end

        # today's reports; none yet → the newest one
        def reports_json(today)
          reports = store.reports(date: today)
          latest = reports.empty? ? store.reports(limit: 1).first : nil
          { reports: reports.map { |r| Busyyaks::API.report(r, store) }, latest: latest && Busyyaks::API.report(latest, store) }
        end

        def year_json
          year = store.daily(mine_only: true)
          { year: year, year_total: Busyyaks::Heatmap.total(year), year_all: Busyyaks::Heatmap.total(store.daily) }
        end

        def scan_json(scan) = scan&.slice(:started_at, :finished_at, :repos, :error)

        def prs_json(prs, slugs)
          prs.map { |p| p.slice(:repo, :number, :title, :url, :merged_at).merge(project_slug: slugs[p[:repo]]) }
        end

        def commits_json(since, projects)
          remotes = projects.to_h { |p| [p[:slug], p[:remote]] }
          web = Busyyaks::RepoWeb.current
          store.commits(since: since, limit: 60).map { |c| Busyyaks::API.commit(c, remotes[c[:project_slug]], web: web) }
        end
      end
    end
  end
end
