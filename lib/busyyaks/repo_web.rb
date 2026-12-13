# frozen_string_literal: true

require_relative "github"
require_relative "repo_id"

module Busyyaks
  # The web port of the vendored CardLinks (its `web:`): a repo's links on whichever git host its remote is on — GitHub
  # (github.com, as before) or a connected Gitea, at the base_url that connection was made with (nothing about
  # the server is written in code). A remote on any other host gets no link (nil), never a guess.
  #   GitHub  <repo>/tree/<branch>  <repo>/blob/<ref>/<path>  <repo>/commit/<sha>  <repo>/pull/<n>
  #   Gitea   <repo>/src/branch/<branch>  <repo>/src/branch/<ref>/<path> (a detached checkout: /src/commit/<sha>/<path>)
  #           <repo>/commit/<sha>  <repo>/pulls/<n>
  class RepoWeb
    # the web port as of the connections now: one read of git_host_connections per port, so a page builds one
    def self.current(db = Kanban.db) = new(GitHosts.connections(db))

    # connections: GitHosts.connections rows (those with a :host are the Gitea ones; :base_url is their web root)
    def initialize(connections)
      @bases = connections.select { _1[:host] }.to_h { [_1[:host], _1[:base_url].to_s.chomp("/")] }.freeze
    end

    def repo_url(remote)
      Github.repo_url(remote) || gitea_url(remote)
    end

    def commit_url(remote, sha) = repo_url(remote)&.then { "#{_1}/commit/#{sha}" }

    def branch_url(repo, branch) = gitea?(repo) ? "#{repo}/src/branch/#{branch}" : "#{repo}/tree/#{branch}"

    # ref is "HEAD" on a detached or unborn checkout: GitHub resolves it; Gitea has no such branch, so a detached checkout
    # (its sha is on the project) goes by commit and an unborn one has no file link
    def blob_url(repo, ref, path, project)
      return "#{repo}/blob/#{ref}/#{path}" unless gitea?(repo)
      return "#{repo}/src/branch/#{ref}/#{path}" unless ref == "HEAD"

      project[:detached_sha] && "#{repo}/src/commit/#{project[:detached_sha]}/#{path}"
    end

    def pr_segment(repo) = gitea?(repo) ? "pulls" : "pull"

    # "Gitea" | "GitHub": the host a repo URL of this port is on (the repo chips' tooltip)
    def label_of(repo) = gitea?(repo) ? "Gitea" : "GitHub"

    def gitea?(repo) = @bases.each_value.any? { repo.to_s.downcase.start_with?("#{_1.downcase}/") }

    # a PR URL's repo this port may link a bare "PR #N" to: GitHub's, or a connected Gitea's — never an arbitrary host a
    # card's pr_url names
    def pr_repo?(repo) = repo.to_s.downcase.start_with?("https://github.com/") || gitea?(repo)

    private

    def gitea_url(remote)
      id = RepoId.of_remote(remote, hosts: @bases.keys) or return nil
      "#{@bases.fetch(RepoId.host_of(id))}/#{RepoId.path_of(id)}"
    end
  end
end
