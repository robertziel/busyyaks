# frozen_string_literal: true

require "json"
require_relative "../../vendor/agents_kanban/ruby/lib/agents_kanban/ci_required"
require_relative "repo_id"
require_relative "pr_states"
require_relative "git_hosts"

module Busyyaks
  # The checks that gate each repo's PR, read from the PROJECTS' stored boards: `ci_required` in a project's
  # .busyyaks/workflow.yml (or the board's Workflow editor) → boards.ci_required. Only the boards of present projects
  # count (projects.present) — never the template, never a session board, never a sub-board (its slug is no project's:
  # a card there is judged by its root project's checks, because the lookup is by REPO, not by board).
  #
  # `CiRequired.load(db)` is one snapshot, taken per poll tick / per read — never at boot — so an edit applies without a
  # restart. Several projects may name one repo: the same set of checks → fine; different sets → that repo answers an
  # error naming it and both projects (`refusal`), never one of the two picked. One broken stored board (not JSON, or a
  # value the parser refuses) refuses only ITS repos: those it names when its JSON is a mapping, else its project's local
  # and public repos; every other project's repos still answer.
  module CiRequired
    # one project's board: its checks per repo as written, or why it cannot be read
    Entry = Struct.new(:slug, :checks, :error, :repos, :updated_at, keyword_init: true)

    module_function

    def load(db)
      hosts = GitHosts.hosts(db)
      rows = db[:projects].where(Sequel[:projects][:present] => true)
                          .join(:boards, project_slug: :slug)
                          .order(Sequel[:projects][:slug])
                          .select(Sequel[:projects][:slug], Sequel[:projects][:local_repo], Sequel[:projects][:public_repo],
                                  Sequel[:boards][:ci_required], Sequel[:boards][:updated_at]).all
      Snapshot.new(rows.map { |r| entry(r, hosts) })
    end

    def entry(row, hosts)
      mine = [row[:local_repo], row[:public_repo]].compact.filter_map { |url| PrStates.slug(url, hosts) }
      raw = row[:ci_required]
      return Entry.new(slug: row[:slug], checks: {}, repos: [], updated_at: row[:updated_at]) if raw.nil? || raw.empty?

      begin
        doc = JSON.parse(raw)
        checks = AgentsKanban::CiRequired.parse!(doc, at: "ci_required")
        Entry.new(slug: row[:slug], checks: checks, repos: checks.keys, updated_at: row[:updated_at])
      rescue JSON::ParserError, AgentsKanban::Invalid => e
        named = doc.is_a?(Hash) ? doc.keys.grep(String) : mine
        Entry.new(slug: row[:slug], error: "the stored ci_required of project #{row[:slug]} is unreadable: #{e.message}",
                  checks: {}, repos: named, updated_at: row[:updated_at])
      end
    end

    # What the stored boards say, per repo (case-insensitive)
    class Snapshot
      def initialize(boards)
        @boards = boards
        @listed = {}  # downcased repo => [[project slug, checks], …]
        @broken = {}  # downcased repo => [error, …]
        @changed = {} # downcased repo => newest board save that names it
        boards.each { |b| index(b) }
      end

      # → the checks of repo (the same on every project that names it) | nil when no project lists it. A conflict or a
      # broken board is `refusal`, asked first.
      def checks(repo) = @listed[key(repo)]&.first&.last

      # → why this repo cannot be judged (two projects name different checks for it, or a board that names it is
      # unreadable), or nil
      def refusal(repo)
        k = key(repo)
        return @broken[k].first if @broken[k]

        lists = @listed[k] or return nil
        other = lists.find { |_, c| c.sort != lists.first.last.sort } or return nil
        first = lists.first
        "ci_required of #{repo} differs between projects: #{first.first} lists #{first.last.inspect}, #{other.first} lists " \
          "#{other.last.inspect} — make both .busyyaks/workflow.yml name the same checks"
      end

      # → why repo's checks cannot be named (`refusal`, or no project lists it), or nil when they can: the one text every
      # reader of a verdict and the poller refuses with
      def why_not(repo)
        why = refusal(repo)
        return why if why || listed?(repo)

        "no required CI contexts for #{repo}: no project's .busyyaks/workflow.yml ci_required lists it"
      end

      def listed?(repo) = @listed.key?(key(repo))

      # → when the newest board save that names repo was made (epoch), nil when none does: a row judged before it was
      # judged by another list
      def changed_at(repo) = @changed[key(repo)]

      private

      def key(repo) = repo.to_s.downcase

      def index(board)
        board.repos.each do |repo|
          k = key(repo)
          @changed[k] = [@changed[k], board.updated_at].compact.max
          (@broken[k] ||= []) << board.error if board.error
        end
        board.checks.each { |repo, list| (@listed[key(repo)] ||= []) << [board.slug, list] }
      end
    end
  end
end
