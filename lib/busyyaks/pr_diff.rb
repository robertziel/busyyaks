# frozen_string_literal: true

require_relative "github_network"

module Busyyaks
  # One pull request as the card dialog's preview shows it (card 735): read live from GitHub by the github service (the
  # token's only holder) when the operator opens it, never stored. The files are read between two reads of the pull: a
  # push in between fails it, so a diff is always the one of the head it names. GitHub sends no patch for a binary or a
  # very large file: patch nil, never an empty diff. At most MAX_FILES files — `files_total` says how many there are.
  class PrDiff
    MAX_FILES = 300
    PER_PAGE = GithubNetwork::PER_PAGE

    class Invalid < StandardError; end

    def self.repo!(repo)
      ok = repo.match?(GithubNetwork::REPO) && repo.split("/").none? { |s| s.match?(/\A\.+\z/) }
      ok ? repo : raise(Invalid, "not a repository: #{repo.inspect}")
    end

    def self.number!(number)
      number.is_a?(Integer) && number.positive? ? number : raise(Invalid, "not a PR number: #{number.inspect}")
    end

    def initialize(client, repo, number)
      @client = client
      @path = "/repos/#{self.class.repo!(repo)}/pulls/#{self.class.number!(number)}"
      @name = "#{repo}##{number}"
    end

    def read
      pr = pull
      total = pr["changed_files"]
      raise GithubNetwork::Error, "#{@name}: the host sent no file count" unless total.is_a?(Integer)

      files = files(total)
      now = pull
      if [pr, now].map { |p| [p.dig("head", "sha"), p.dig("base", "sha")] }.uniq.size > 1
        raise GithubNetwork::Error, "#{@name} changed while it was read: open it again"
      end

      { title: pr["title"], body: pr["body"], state: state(pr), head: pr.dig("head", "sha"), base: pr.dig("base", "ref"),
        branch: pr.dig("head", "ref"), additions: pr["additions"], deletions: pr["deletions"],
        files_total: total, files: files, }
    end

    private

    def pull = @client.get(@path).body

    def state(pull)
      return "merged" if pull["merged"]
      return pull["state"] unless pull["state"] == "open"

      pull["draft"] ? "draft" : "open"
    end

    def files(total)
      pages = ([total, MAX_FILES].min / PER_PAGE.to_f).ceil
      (1..pages).flat_map { |n| @client.get("#{@path}/files?per_page=#{PER_PAGE}&page=#{n}").body }.map do |f|
        { path: f["filename"], previous: f["previous_filename"], status: f["status"], additions: f["additions"],
          deletions: f["deletions"], patch: f["patch"], }
      end
    end
  end
end
