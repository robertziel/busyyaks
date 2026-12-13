# frozen_string_literal: true

module Busyyaks
  # The one convention for naming a repo on any git host, used wherever a repo is a key: a card's PR entry
  # (`prs[].repo`, written by the engine), gh_pr_states.repo, gh_pr_checks.repo, the projects' ci_required,
  # the PR roles' repo lists.
  #   github.com repo → "owner/name"                     (unchanged: every stored row stays valid)
  #   any other host  → "<host>/owner/name"              (host lowercase, with its :port when it has one)
  # So no table needs a key of its own: a host-less id is GitHub's, anything else says where it lives.
  module RepoId
    GITHUB = "github.com"
    # one path segment: word characters, dots and dashes, but never only dots ("." and ".." walk out of the repo)
    SEGMENT = /(?!\.+(?![\w.-]))[\w.-]+/
    PATH = %r{#{SEGMENT}/#{SEGMENT}}
    HOSTNAME = /[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)*/i
    HOST = /#{HOSTNAME}(?::\d{1,5})?/
    REMOTE = %r{\A(?:(?<web>https://)|ssh://[\w.-]+@|[\w.-]+@)(?<host>[A-Za-z0-9.-]+)(?::(?<port>\d+))?[:/](?<path>[\w.-]+/[\w.-]+?)(?:\.git)?/?\z}
    ID = %r{\A(?:(?<host>#{HOST})/)?(?<path>#{PATH})\z}

    # a PR's web URL: https://github.com/<owner>/<repo>/pull/<n>, or https://<host>/<owner>/<repo>/pulls/<n> (/pull/<n>
    # too) on any other host. The same grammar as the engine's Store::PR_URL — the id it stores in `prs[].repo`
    # (test/unit/repo_id_test.rb pins the two together).
    PR_URL = %r{\Ahttps://(?:github\.com/(?<gh>#{PATH})/pull/(?<ghn>[1-9]\d*)|(?!github\.com/)(?<host>#{HOST})/(?<path>#{PATH})/pulls?/(?<n>[1-9]\d*))\z}i

    module_function

    # → [repo id, number] of a PR's web URL, nil when it is none
    def of_pr_url(url)
      m = url.to_s.match(PR_URL) or return nil
      m[:gh] ? [m[:gh], m[:ghn].to_i] : ["#{m[:host].downcase}/#{m[:path]}", m[:n].to_i]
    end

    # the id of a repo's web (https) URL, or of an ssh / scp-style remote — on github.com, or on one of `hosts` (the
    # connected non-GitHub hosts, as "host[:port]"). An https remote is matched with its port (the web port: another
    # port on the same name is another server); an ssh one by name only (its port is not the web port). nil for a remote
    # on any other host, or whose path has a dot-only segment: never a guess.
    def of_remote(remote, hosts:)
      m = remote.to_s.match(REMOTE) or return nil
      return nil unless m[:path].match?(/\A#{PATH}\z/o)

      host = m[:host].downcase
      return m[:path] if host == GITHUB

      web = hosts.find { |h| web_match?(h.downcase, host, m[:web], m[:port]) }
      web && "#{web.downcase}/#{m[:path]}"
    end

    # a connected host "name[:port]" is this remote's: by name, and for an https remote also by the port it names (none =
    # the connection has none either)
    def web_match?(connected, host, https, port)
      name, cport = connected.split(":")
      name == host && (!https || port == cport)
    end
    private_class_method :web_match?

    # the host part of an id, nil for a GitHub one
    def host_of(id) = id.to_s.match(ID)&.[](:host)&.downcase

    # owner/name: what the host's API takes in its paths
    def path_of(id) = id.to_s.match(ID)&.[](:path) || raise(ArgumentError, "not a repo id: #{id.inspect}")

    def valid?(id) = id.to_s.match?(ID)

    # "github" | "gitea": which provider speaks for the host of this id (only Gitea is supported beside GitHub)
    def provider_of(id) = host_of(id) ? "gitea" : "github"

    # how a message names the host of this id
    def label_of(id) = host_of(id) ? "Gitea" : "GitHub"
  end
end
