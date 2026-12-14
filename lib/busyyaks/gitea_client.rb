# frozen_string_literal: true

require "json"
require "time"
require "uri"
require_relative "github_network"
require_relative "repo_id"

module Busyyaks
  # Gitea's REST API behind the interface the pollers (PrStates::Poller, CiChecks::Poller) and PrDiff use for GitHub
  #: `get(path, accept:, etag:, missing_ok:)` → GithubNetwork::Page, `calls`, `not_modified`, `rate`. The
  # pollers ask for GitHub-shaped paths ("/repos/o/r/pulls/7"); each is mapped here to the Gitea endpoint (field
  # names read off the host's swagger, /swagger.v1.json) and answered as GitHub's body, so the pollers hold no Gitea
  # branch. A path with no mapping RAISES — never a guessed answer.
  #
  #   /user                                    GET /user                                   login
  #   /repos/o/r/pulls/N                       GET .../pulls/N        state, merged, merged_at, closed_at, title, html_url,
  #                                            draft, mergeable (bool → mergeable_state clean / dirty / unknown; draft →
  #                                            draft), merge_commit_sha, head/base {ref, sha}, auto_merge (the scheduled
  #                                            merge; null = none)
  #   /repos/o/r/pulls/N/files?page=P          GET .../pulls/N/files + .../pulls/N.diff    the WHOLE list on page 1 (at most
  #                                            MAX_FILES), page 2+ empty; `patch` cut out of the diff per file (nil when the
  #                                            diff has none for it: binary, mode only, a quoted name)
  #   /repos/o/r/commits/SHA/status?page=P     GET .../commits/SHA/statuses                the WHOLE history on page 1, reduced
  #                                            to one status per context (`newest_per_context`): success → success,
  #                                            pending|running → pending, failure|error|warning → failure (a warning is not
  #                                            green); any other value RAISES. A `skipped` job ran nothing: it says nothing,
  #                                            never success. A Gitea Actions context `<workflow> / <job> (<event>)` is read
  #                                            as `<workflow> / <job>`. Gitea reports a queued and a running Actions job both as
  #                                            `pending`; only the description tells them apart (read off Gitea's
  #                                            services/actions/commit_status.go): "Waiting to run" (waiting for a runner),
  #                                            "Waiting for needed jobs" (behind `needs`) and "Blocked by required conditions"
  #                                            (older Gitea: the same wait) are QUEUED; "In progress" and "Canceling" run.
  #                                            The status then carries `queued: true` — only for a pending status of an Actions
  #                                            context with one of those texts. Any other description on a pending Actions
  #                                            context (an empty one too) is still pending, never green and never queued, but
  #                                            the status carries `unrecognised: 'state text not recognised: "<text>"'` (text
  #                                            cut to 80 characters). Any other CI (jenkins/ci) is `queued: false`: running,
  #                                            as before. Never guessed.
  #   /repos/o/r/commits/SHA/check-runs?…      none: Gitea has no check runs (Actions report as commit statuses), so the
  #                                            answer is an empty list WITHOUT a request — the source does not exist here
  #   /repos/o/r/issues/N/events?…             GET .../issues/N/timeline    close → closed, reopen → reopened, delete_branch →
  #                                            head_ref_deleted; the other entries are dropped (PrStates reads these only)
  #   /repos/o/r/branches/B                    GET .../branches/B           commit.id → commit.sha
  #   /repos/o/r/compare/A...B                 GET .../compare/A...B        status ahead | identical | behind | diverged from
  #                                            the merge base (Gitea gives no status field)
  # Lists are paged by Gitea (its own page cap, `limit`): the client reads every page up to the server's X-Total-Count;
  # a short read of the statuses raises. Gitea sends no rate-limit headers: `rate` stays empty.
  # ETag: sent on the single-request endpoints (pull, branch, compare) when the caller has one; the multi-request lists
  # carry none, so they are never conditional.
  class GiteaClient
    attr_reader :calls, :not_modified, :rate

    LIMIT = 50 # the page size asked; a server caps it (MAX_RESPONSE_ITEMS), the total decides when a list is whole
    MAX_FILES = 300 # PrDiff::MAX_FILES
    MAX_PAGES = 200
    OWNER_REPO = %r{/repos/(?<repo>#{RepoId::PATH})}
    STATUS = { "success" => "success", "pending" => "pending", "running" => "pending", "failure" => "failure",
               "error" => "failure", "warning" => "failure", }.freeze
    SKIPPED = "skipped"
    # Gitea's own descriptions of an Actions job that has not started (services/actions/commit_status.go)
    QUEUED_TEXTS = ["Waiting to run", "Waiting for needed jobs", "Blocked by required conditions"].freeze
    RUNNING_TEXTS = ["In progress", "Canceling"].freeze # the others Gitea writes on a pending Actions status
    NOTE_TEXT_MAX = 80
    UNRECOGNISED = "state text not recognised: "
    EVENTS = { "close" => "closed", "reopen" => "reopened", "delete_branch" => "head_ref_deleted" }.freeze
    FILE_STATUS = { "deleted" => "removed" }.freeze

    def initialize(token:, base_url:, http: GithubNetwork::Http.new(label: "Gitea"))
      raise GithubNetwork::Error, "the Gitea token is empty" if token.to_s.strip.empty?

      @token = token
      @api = "#{base_url.to_s.chomp('/')}/api/v1"
      @origin = origin_of(base_url)
      @http = http
      @calls = 0
      @not_modified = 0
      @rate = {}
    end

    # `accept:` (the pollers pass GitHub's media type) is not used: Gitea answers JSON
    def get(path, etag: nil, missing_ok: false, **)
      case path
      when %r{\A/user\z} then single("/user", etag, missing_ok) { _1 }
      when %r{\A#{OWNER_REPO}/pulls/(?<n>\d+)\z} then pull(Regexp.last_match, etag, missing_ok)
      when %r{\A#{OWNER_REPO}/pulls/(?<n>\d+)/files\?per_page=\d+&page=(?<page>\d+)\z} then files(Regexp.last_match)
      when %r{\A#{OWNER_REPO}/commits/(?<sha>\h+)/status\?per_page=\d+&page=(?<page>\d+)\z} then statuses(Regexp.last_match)
      when %r{\A#{OWNER_REPO}/commits/\h+/check-runs\?} then page({ "total_count" => 0, "check_runs" => [] })
      when %r{\A#{OWNER_REPO}/issues/(?<n>\d+)/events\?} then events(Regexp.last_match)
      when %r{\A#{OWNER_REPO}/branches/(?<branch>[^/?]+)\z} then branch(Regexp.last_match, etag, missing_ok)
      when %r{\A#{OWNER_REPO}/compare/(?<a>\h+)\.\.\.(?<b>\h+)\z} then compare(Regexp.last_match, etag, missing_ok)
      else raise GithubNetwork::Error, "Gitea: no mapping for #{path} — never guessed"
      end
    end

    private

    def page(body, etag: nil) = GithubNetwork::Page.new(status: 200, body: JSON.parse(JSON.generate(body)), etag: etag)

    # one request, its body mapped by the block; 304 and (missing_ok) 404 as GithubNetwork::Client answers them
    def single(path, etag, missing_ok)
      status, h, body = request(path, etag: etag)
      if status == 304
        @not_modified += 1
        return GithubNetwork::Page.new(status: 304)
      end
      @calls += 1
      return GithubNetwork::Page.new(status: 404) if status == 404 && missing_ok

      fail!(status, h, body, path) unless status == 200
      GithubNetwork::Page.new(status: 200, body: yield(parse(body, path)), etag: h["etag"])
    end

    def request(path, etag: nil, accept: "application/json")
      headers = { "Authorization" => "token #{@token}", "Accept" => accept, "User-Agent" => "busyyaks-gitea" }
      headers["If-None-Match"] = etag if etag
      @http.get("#{@api}#{path}", headers)
    end

    # the body as the endpoint's shape: an object (as: Hash) or a list (as: Array); another JSON value is a refusal
    def parse(body, path, as: Hash)
      got = JSON.parse(body)
      return got if got.is_a?(as)

      raise GithubNetwork::Error, "Gitea answered #{path} with #{got.class.name.downcase} JSON, not #{as.name.downcase} JSON"
    rescue JSON::ParserError => e
      raise GithubNetwork::Error, "Gitea answered #{path} with non-JSON: #{e.message[0, 80]}"
    end

    def fail!(status, headers, body, path)
      msg = GithubNetwork.error_text(body)
      raise GithubNetwork::Rejected, "Gitea rejected the token (#{status}) at #{path}: #{msg}" if [401, 403].include?(status)

      if status == 429
        after = headers["retry-after"]&.match?(/\A\d+\z/) ? headers["retry-after"].to_i : nil
        raise GithubNetwork::RateLimited.new("Gitea rate limited at #{path}: #{msg}", retry_after: after)
      end
      raise GithubNetwork::Error, "Gitea #{status} at #{path}: #{msg}"
    end

    def pull(m, etag, missing_ok)
      single("/repos/#{m[:repo]}/pulls/#{m[:n]}", etag, missing_ok) do |b|
        b.merge("mergeable_state" => mergeable_state(b))
      end
    end

    # Gitea's `mergeable` is whether the merge would conflict (branch rules and checks are not in it): true → clean,
    # false → dirty, not computed (null) → unknown, which the pollers read as "computing"
    def mergeable_state(pull)
      return "draft" if pull["draft"]

      { true => "clean", false => "dirty" }.fetch(pull["mergeable"], "unknown")
    end

    # every page of a Gitea list → [items, X-Total-Count | nil]; read until the total (no total: until an empty page)
    def listed(path, cap: nil)
      items = []
      total = nil
      (1..MAX_PAGES).each do |n|
        status, h, body = request("#{path}#{path.include?('?') ? '&' : '?'}limit=#{LIMIT}&page=#{n}")
        @calls += 1
        fail!(status, h, body, path) unless status == 200
        total ||= h["x-total-count"]&.to_i
        got = parse(body, path, as: Array)
        got = yield(got) if block_given?
        items.concat(got)
        return [items, total] if got.empty? || (total && items.size >= total) || (cap && items.size >= cap)
      end
      raise GithubNetwork::Error, "Gitea: #{path} has more than #{MAX_PAGES} pages"
    end

    def files(m)
      return page([]) if m[:page].to_i > 1

      list, = listed("/repos/#{m[:repo]}/pulls/#{m[:n]}/files", cap: MAX_FILES)
      patches = patches(diff("/repos/#{m[:repo]}/pulls/#{m[:n]}.diff"))
      page(list.first(MAX_FILES).map { file(_1, patches) })
    end

    def file(f, patches)
      name = f["filename"]
      old = f["previous_filename"].to_s.empty? ? name : f["previous_filename"]
      { "filename" => name, "previous_filename" => f["previous_filename"].to_s.empty? ? nil : f["previous_filename"],
        "status" => FILE_STATUS.fetch(f["status"], f["status"]), "additions" => f["additions"],
        "deletions" => f["deletions"], "patch" => patches["diff --git a/#{old} b/#{name}"], }
    end

    def diff(path)
      status, h, body = request(path, accept: "text/plain")
      @calls += 1
      fail!(status, h, body, path) unless status == 200
      body.dup.force_encoding(Encoding::UTF_8).scrub
    end

    # the unified diff cut per file: "diff --git a/<old> b/<new>" line → the text from its first hunk on (what GitHub
    # calls `patch`), nil for a file with no hunk
    def patches(text)
      text.split(/^(?=diff --git )/).to_h do |section|
        at = section.index(/^@@/)
        [section.lines.first.to_s.chomp, at ? section[at..].chomp : nil]
      end
    end

    def statuses(m)
      return page({ "total_count" => 0, "statuses" => [] }) if m[:page].to_i > 1

      # `highestindex` = Gitea's name for the per-commit number (the `id`) counting UP, a strict order (many statuses share
      # one second): a status posted while the pages are read lands at the end, never shifts one out of a page. Counted by
      # id, so a status read twice never stands in for one that was missed.
      path = "/repos/#{m[:repo]}/commits/#{m[:sha]}/statuses?sort=highestindex"
      list, total = listed(path)
      raise GithubNetwork::Error, "Gitea: #{path} has no X-Total-Count" unless total

      list = list.uniq { id_of(_1, m) }
      if list.size < total
        raise GithubNetwork::Error, "Gitea counts #{total} statuses at #{path} but #{list.size} were read"
      end

      kept = newest_per_context(list, m)
      page({ "total_count" => kept.size, "statuses" => kept })
    end

    # Gitea Actions posts one status per job AND event: `<workflow> / <job> (push)` for a merge commit, `… (pull_request)`
    # for a PR head. The event is cut off, so one required name (`ci / ci`) holds for both. A context of any other shape
    # (`jenkins/ci`) is kept as it is.
    ACTIONS_CONTEXT = %r{\A(?<name>.+ / .+) \([a-z_]+\)\z}

    def context_of(context)
      ACTIONS_CONTEXT.match(context.to_s)&.[](:name) || context
    end

    # The commit's status HISTORY → one status per context. Not Gitea's combined status: that keeps the last one posted
    # under a name, and a `skipped` job (its event did not apply: the `push` run of a PR's branch) posts under the same
    # name as the job that decides.
    #   1. each job (context + target_url) is judged by its LAST status (the id counts up per commit): a skipped job may
    #      post `pending` first
    #   2. a job that ended `skipped` ran nothing, so it is dropped: alone, its context is not reported (the gate waits);
    #      beside a real result, whichever came first, that result stands
    #   3. of one context's remaining jobs (a re-run) the newest is read
    #   4. both events can post on one sha: the newest by updated_at, then created_at. Two at the same instant with
    #      different states, or times that cannot be read, raise: which is newer is unknown, never guessed.
    def newest_per_context(list, m)
      ran = last_per(list, m) { _1.values_at("context", "target_url") }.reject { _1["status"] == SKIPPED }
      last_per(ran, m) { _1["context"] }.map { status_of(_1, m) }.group_by { _1["context"] }.values.map do |same|
        next same.first if same.size == 1

        newest = same.group_by { |s| status_time(s, m) }.max_by(&:first).last
        if newest.map { _1["state"] }.uniq.size > 1
          raise GithubNetwork::Error, "Gitea #{m[:repo]} #{m[:sha][0, 7]}: status #{newest.first['context']} was " \
                                      "posted at the same time with different states by more than one event"
        end

        newest.first
      end
    end

    # the status with the highest id of each group
    def last_per(list, m, &) = list.group_by(&).values.map { |same| same.max_by { id_of(_1, m) } }

    def id_of(s, m)
      return s["id"] if s["id"].is_a?(Integer)

      raise GithubNetwork::Error, "Gitea #{m[:repo]} #{m[:sha][0, 7]}: status #{s['context']} has no id"
    end

    def status_time(s, m)
      [s["updated_at"], s["created_at"]].map do |t|
        Time.iso8601(t.to_s)
      rescue ArgumentError
        raise GithubNetwork::Error, "Gitea #{m[:repo]} #{m[:sha][0, 7]}: status #{s['context']} has no readable " \
                                    "time (#{t.inspect}), so the newest of its events cannot be told"
      end
    end

    def status_of(s, m)
      state = STATUS[s["status"]] or
        raise GithubNetwork::Error, "Gitea #{m[:repo]} #{m[:sha][0, 7]}: status #{s['context']} is #{s['status'].inspect}"
      { "context" => context_of(s["context"]), "state" => state, "created_at" => s["created_at"],
        "updated_at" => s["updated_at"], "target_url" => build_url(s["target_url"]), "queued" => queued?(s, state),
        "unrecognised" => unrecognised(s, state), }.compact
    end

    # a pending Actions status whose description is none of Gitea's own (QUEUED_TEXTS, RUNNING_TEXTS, empty included): still
    # unfinished, but said — never read as running by guess
    def unrecognised(status, state)
      return unless state == "pending" && ACTIONS_CONTEXT.match?(status["context"].to_s)

      text = status["description"].to_s
      return if QUEUED_TEXTS.include?(text) || RUNNING_TEXTS.include?(text)

      "#{UNRECOGNISED}#{text[0, NOTE_TEXT_MAX].inspect}"
    end

    # a pending status of a Gitea Actions job that has not started: only Gitea's own waiting texts say so
    def queued?(status, state)
      state == "pending" && ACTIONS_CONTEXT.match?(status["context"].to_s) && QUEUED_TEXTS.include?(status["description"])
    end

    # Gitea Actions statuses carry a path (`/o/r/actions/runs/360/jobs/1`), other CI an absolute URL. A path is the build's
    # page on this Gitea: it becomes `<origin of base_url><path>`. An http(s) URL stays; anything else is not a link: nil.
    # Origin only, never base_url's path: Gitea builds that target_url from run.Link() = repo.Link() + "/actions/runs/N", and
    # repo.Link() already starts with setting.AppSubURL, so a Gitea under /git sends "/git/o/r/actions/..." — joining it to
    # "https://h/git" would double the sub-path.
    def build_url(url)
      url = url.to_s
      return "#{@origin}#{url}" if url.start_with?("/") && !url.start_with?("//")

      url.match?(%r{\Ahttps?://[^\s/]}i) ? url : nil
    end

    def origin_of(base_url)
      uri = URI.parse(base_url.to_s)
      unless uri.is_a?(URI::HTTP) && uri.host
        raise GithubNetwork::Error, "the Gitea base URL #{base_url.to_s.inspect} is not an http(s) URL"
      end

      "#{uri.scheme}://#{uri.host}#{":#{uri.port}" unless uri.port == uri.default_port}"
    rescue URI::InvalidURIError
      raise GithubNetwork::Error, "the Gitea base URL #{base_url.to_s.inspect} is not a URL"
    end

    def events(m)
      list, = listed("/repos/#{m[:repo]}/issues/#{m[:n]}/timeline")
      page(list.filter_map do |c|
        kind = EVENTS[c["type"]] or next
        { "event" => kind, "created_at" => c["created_at"], "actor" => { "login" => c.dig("user", "login") } }
      end)
    end

    def branch(m, etag, missing_ok)
      name = URI.decode_www_form_component(m[:branch]).split("/").map { URI.encode_www_form_component(_1) }.join("/")
      single("/repos/#{m[:repo]}/branches/#{name}", etag, missing_ok) do |b|
        sha = b.dig("commit", "id") or raise GithubNetwork::Error, "Gitea: branch #{m[:branch]} has no commit id"
        { "name" => b["name"], "commit" => { "sha" => sha } }
      end
    end

    # compare a...b: a's relation to b from the merge base (Gitea answers commits and merge_base_commit only)
    def compare(m, etag, missing_ok)
      single("/repos/#{m[:repo]}/compare/#{m[:a]}...#{m[:b]}", etag, missing_ok) do |b|
        base = b.dig("merge_base_commit", "sha") or raise GithubNetwork::Error, "Gitea: compare has no merge base"
        { "status" => relation(base, m[:a], m[:b]) }
      end
    end

    def relation(base, from, to)
      return "identical" if from == to
      return "ahead" if base == from
      return "behind" if base == to

      "diverged"
    end
  end
end
