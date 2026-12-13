# frozen_string_literal: true

require_relative "git_hosts"
require_relative "github_network"
require_relative "kanban"

module Busyyaks
  # Settings → Git hosts as [status, body]; the actions are one line each.
  #   show                       → 200 {providers: [{key, label, available, note, server}], connections: [{provider, label,
  #                                login, base_url, host, token_hint, author, at}] (one per connected provider), collector:
  #                                {ok, error, at} | null (the last GitHub run of the connected GitHub login)}
  #   connect(body, by)          → the github service's answer: 200 {connection, connections} · 422 refused (unknown /
  #                                coming-soon provider, a token the host rejects, a Gitea server URL that is not
  #                                https://host[:port]) · 503 the service is down · 504 no answer
  #   test(provider, by)         → 200 {ok: true, login, same} (that provider's stored token asked again, nothing
  #                                written) · 422 · 503 · 504
  #   disconnect(provider, by)   → 200 {connections} (that provider off, the others stay) · 422 · 503 · 504
  module GitHostsAPI
    module_function

    def show(db: Kanban.db)
      conns = GitHosts.connections(db)
      [200, { providers: GitHosts.listing, connections: conns, collector: collector(db, conns) }]
    end

    def connect(body, by:, client: GitHosts::Client)
      return [422, { error: "body must be an object {provider, token, base_url}" }] unless body.is_a?(Hash)

      relay { client.connect(body["provider"].to_s, body["token"].to_s, by: by, base_url: body["base_url"]) }
    end

    def disconnect(provider, by:, client: GitHosts::Client) = relay { client.disconnect(provider, by: by) }
    # Test connection: the stored token checked again by its host → 200 {ok, login, same} · 422 · 503 · 504
    def test(provider, by:, client: GitHosts::Client) = relay { client.test(provider, by: by) }

    def relay
      yield
    rescue GitHosts::Client::Unavailable => e
      [503, { error: e.message }]
    rescue GitHosts::Client::NoAnswer => e
      [504, { error: e.message }]
    end

    def collector(db, conns)
      github = conns.find { _1[:provider] == "github" } or return nil

      run = GithubNetwork::Data.new(db).last_run(github[:login])
      run && { ok: run[:ok] ? true : false, error: run[:error], at: run[:finished_at] }
    end
  end
end
