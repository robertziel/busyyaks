# frozen_string_literal: true

require "json"
require "set"
require "date"
require "time"
require "rack/utils"
require_relative "config"
require_relative "git_hosts"
require_relative "scanner"
require_relative "git_read"
require_relative "store"
require_relative "report_blocks"
require_relative "markdown"
require_relative "kanban"
require_relative "board_agents"
require_relative "daily_report_settings"
require_relative "github_network"
require_relative "scan_freshness"
require_relative "clock"
require_relative "mcp_call_log"

module Busyyaks
  # MCP over Streamable HTTP (JSON responses, no SSE stream), at POST /mcp.
  # Bearer MCP_TOKEN required; any Origin header is refused (no browser should ever call this).
  # A second bearer, MCP_REPORT_TOKEN, is the daily report's (bin/daily-report and its runner — a model that reads
  # untrusted text: commit subjects, the GitHub feed): it lists and calls only REPORT_TOOLS — reads + check/post_report,
  # nothing that writes a card, a note or anything typed into a session.
  class McpServer
    PROTOCOLS = %w[2025-11-25 2025-06-18 2025-03-26 2024-11-05].freeze
    INFO = { name: "busyyaks", version: "0.5.0" }.freeze

    TOOLS = [
      { name: "whats_new",
        description: "Everything new on a day: that day's reports, commits per repo since local midnight, " \
                     "repos with uncommitted or unpushed work.",
        inputSchema: { type: "object", properties: {
          date: { type: "string", description: "YYYY-MM-DD; today when omitted" },
        }, }, },
      { name: "list_projects",
        description: "Tracked git repos with branch, last commit, commits/mine in the scan window, dirty files, " \
                     "unpushed commits.",
        inputSchema: { type: "object", properties: {
          own: { type: "boolean", description: "true = own repos, false = upstream clones; all when omitted" },
          active_days: { type: "integer", description: "only repos with a commit in the last N days" },
        }, }, },
      { name: "project",
        description: "One repo: state, recent commits, notes.",
        inputSchema: { type: "object", properties: { slug: { type: "string" }, limit: { type: "integer" } },
                       required: ["slug"], }, },
      { name: "daily_facts",
        description: "The numbers for a daily report, computed here (never count or estimate them yourself): " \
                     "commits in the last `hours` vs the `hours` before, each active repo (commits, prev, mine, " \
                     "branch, upstream, dirty, dirty_paths, unpushed, subjects, churn with per-commit paths), " \
                     "pending work over every repo (dirty / unpushed / " \
                     "own repos with no upstream), kanban cards waiting for the operator on every board " \
                     "(human_input: an agent's open question; human_check: work to check that can be approved now; " \
                     "no_progress: work cards the progress watch escalated — no progress for too long; " \
                     "waiting_for_ci: gate cards whose CI is not green yet, not counted; blocked_external: cards " \
                     "waiting for another card, CI or a third party, not counted; approved: gate cards the operator " \
                     "approved that their agent carries on (merging), not counted; acknowledged: gate cards the operator " \
                     "acknowledged — they chose to wait, not counted, never under Needs you) and per-column card " \
                     "counts, the previous report of `series` with its headline figures, the last scan.",
        inputSchema: { type: "object", properties: {
          hours: { type: "integer", description: "window length, 1-168 (24 for a daily report)" },
          series: { type: "string",
                    description: "title prefix of the previous report to compare with, e.g. \"Daily report\"", },
        }, required: %w[hours series], }, },
      { name: "report_components",
        description: "The report UI component library: tl:stats, tl:cards, tl:flags, tl:needs, tl:churn, tl:repos, " \
                     "tl:actions, tl:callout, tl:bars, tl:progress, tl:diffstat, tl:timeline, tl:spark, tl:kv, " \
                     "tl:github blocks and inline repo/status tokens, with schema and an example each, and the " \
                     "daily report layout. Read before writing a report.",
        inputSchema: { type: "object", properties: {} }, },
      { name: "check_report",
        description: "Check a report's markdown before posting: lists every tl:* block that would render as an " \
                     "error box (with the reason) and every repo chip that names an untracked repo. Posts nothing.",
        inputSchema: { type: "object", properties: { body_markdown: { type: "string" } },
                       required: ["body_markdown"], }, },
      { name: "post_report",
        description: "Publish a report (markdown) to the dashboard. The daily report goes here. Build it from the " \
                     "components in report_components (fenced ```tl:<name> YAML blocks) — rich UI instead of plain " \
                     "tables.",
        inputSchema: { type: "object", properties: {
          title: { type: "string" }, body_markdown: { type: "string" },
          author: { type: "string", description: "who wrote it, e.g. the agent/model name" },
          date: { type: "string", description: "YYYY-MM-DD; today when omitted" },
        }, required: %w[title body_markdown author], }, },
      { name: "list_reports",
        description: "Recent reports (id, date, title, author).",
        inputSchema: { type: "object", properties: { limit: { type: "integer" }, date: { type: "string" } } }, },
      { name: "get_report",
        description: "Full markdown of one report.",
        inputSchema: { type: "object", properties: { id: { type: "integer" } }, required: ["id"] }, },
      { name: "add_note",
        description: "Attach a note to a repo (or a general note when project is omitted).",
        inputSchema: { type: "object", properties: {
          body: { type: "string" }, author: { type: "string" }, project: { type: "string" },
        }, required: %w[body author], }, },
      { name: "list_notes",
        description: "Notes, newest first; one repo's when project is given.",
        inputSchema: { type: "object", properties: { project: { type: "string" }, limit: { type: "integer" } } }, },
      { name: "github_network",
        description: "The operator's GitHub network in the last `hours`, from the collector's snapshots: repos the " \
                     "people they follow starred (grouped per repo, starred by most followees first, with " \
                     "description / language / stars / topics), accounts those people started following (with who " \
                     "followed them), the operator's dashboard feed (github.com/feed: releases, new repos, repos " \
                     "made public, forks, members, tags, stars not already under repos — releases and new repos " \
                     "first; pushes summarised per repo; every event grouped by repo then type with actors; " \
                     "comments / issues / PRs / reviews counted) and the collector's status (last run, error, rate " \
                     "limit left, feed coverage). block_markdown is the ready tl:github block: paste it verbatim " \
                     "into a report.",
        inputSchema: { type: "object", properties: {
          hours: { type: "integer", description: "window length, 1-#{GithubNetwork::MAX_HOURS} (24 for a daily report)" },
        }, required: %w[hours], }, },
      { name: "scan_now",
        description: "Rescan every repo now (git log/status/upstream); returns repo count and duration.",
        inputSchema: { type: "object", properties: {} }, },
      { name: "daily_report_config",
        description: "How the daily report runs on this deployment (the current revision of Settings → Daily report, " \
                     "validated against config/busyyaks.yml daily_report_runners): {configured: true, config: {schedule, " \
                     "cutoff, timeouts, gateway, models, runner (type + its keys)}}, or {configured: false, reason} when " \
                     "none is saved or the current one does not run. bin/daily-report and the timer installer read it here.",
        inputSchema: { type: "object", properties: {} }, },
    ].freeze

    class ToolError < StandardError; end
    # a token asking for a tool its scope does not have (logged `refused`, answered like any tool error)
    class ScopeRefused < ToolError; end

    # A board's agent types (the repo's .busyyaks/agents.yml, BoardAgents) — a board tool (MCP_BOARD_TOKEN)
    BOARD_AGENTS = "board_agents"
    BOARD_AGENTS_TOOL = {
      name: BOARD_AGENTS,
      description: "Which agent type works each column of a board: the repo's .busyyaks/agents.yml as a " \
                   "launch reads it — state (loaded · none · left: <why>, an untrusted repo's file is not read), the " \
                   "opt-in types the board uses, its own roles (each a type + a brief), and per column `takes` (the " \
                   "type or role kanban_spawn must start for a card there; null = any type the board runs) with the " \
                   "`spawn` arguments to pass. An opt-in type the board does not use is never started. The rule holds " \
                   "where a session TAKES a card — kanban_spawn, kanban_assign_worker, kanban_claim; a card its " \
                   "session moves or hands off into a mapped column keeps that session.",
      inputSchema: { type: "object", properties: { project: { type: "string", description: "project slug" } },
                     required: ["project"], },
    }.freeze

    # kanban_spawn's definition + `role`
    def spawn_with_role(t)
      schema = t[:inputSchema]
      t.merge(description: "#{t[:description]} A board whose .busyyaks/agents.yml maps the card's column starts only " \
                           "that type or role (board_agents lists them); role = one of the board's roles, with type = " \
                           "the type it runs as; an opt-in type only on a board that uses it.",
              inputSchema: schema.merge(properties: schema[:properties].merge(
                role: { type: "string", description: "a role of the board's .busyyaks/agents.yml (board_agents)" },
              )))
    end

    # What MCP_REPORT_TOKEN may call: the reads the daily report makes, check_report and post_report. Never scan_now: a
    # scan runs git on repos busyyaks does not control inside this process, which holds the launcher socket.
    REPORT_TOOLS = %w[whats_new list_projects project daily_facts report_components check_report post_report list_reports
                      get_report list_notes github_network daily_report_config
                      kanban_board kanban_card kanban_workflow].freeze
    # the board token's instructions (a session busyyaks launched): its board workflow is the busyyaks skill
    BOARD_NOTE = "The kanban_* tools serve this board session; its workflow is the busyyaks skill it was started with."

    # bin/daily-report's placeholders ("<series> FAILED", "<series> NOT RUN — …"): never a previous report.
    NOT_A_REPORT = /\b(FAILED|NOT RUN|NOT CONFIGURED)\b/
    CHURN_PATHS_MAX = 15
    # MCP_TOKEN and MCP_REPORT_TOKEN: shorter → the server refuses to boot (bin/setup check refuses the same)
    MIN_TOKEN_CHARS = 32

    # sessions: -> live tmux session names for kanban_claim (nil = the host launcher's `sessions` op).
    # scan_interval: -> the scanner's current scan_interval_seconds (Settings → Runtime; asked per call, so a
    # save applies at once): last_scan is `stale` when it finished longer ago
    # than 3 × the interval + min(its duration, one interval), more than 60 s in the future, or a row with no start /
    # a negative duration (ScanFreshness)
    def initialize(token:, report_token:, board_token:, scan_interval:, call_log:, store: nil, config: nil, clock: -> {
 Busyyaks::Clock.now }, sessions: nil)
      tokens = { "MCP_TOKEN" => token, "MCP_REPORT_TOKEN" => report_token, "MCP_BOARD_TOKEN" => board_token }
      tokens.each do |key, value|
        next if value.to_s.length >= MIN_TOKEN_CHARS

        raise KeyError, "#{key} is #{value.to_s.length} characters; at least #{MIN_TOKEN_CHARS}: " \
                        "empty it in .env and run bin/setup (it writes a new one)"
      end
      raise KeyError, "MCP_REPORT_TOKEN must differ from MCP_TOKEN" if report_token == token
      raise KeyError, "MCP_BOARD_TOKEN must differ from MCP_TOKEN and MCP_REPORT_TOKEN" \
        if [token, report_token].include?(board_token)

      raise ArgumentError, "scan_interval must be a callable returning seconds" unless scan_interval.respond_to?(:call)

      @token = token
      @report_token = report_token
      @board_token = board_token
      @scan_interval = scan_interval
      @call_log = call_log
      @store = store
      @config = config
      @clock = clock
      @sessions = sessions
    end

    def call(env)
      return plain(404, "not found") unless env["PATH_INFO"] == "/mcp"
      return plain(403, "browser origins are refused") if env["HTTP_ORIGIN"]
      scope = scope_of(env["HTTP_AUTHORIZATION"].to_s)
      unless scope
        log_refused(env)
        return plain(401, "bearer token required")
      end
      return [405, { "allow" => "POST" }, []] unless env["REQUEST_METHOD"] == "POST"

      msg = begin
        JSON.parse(env["rack.input"].read)
      rescue JSON::ParserError
        :parse_error
      end
      if msg == :parse_error
        return rejected(env, scope, "(parse error)", "parse_error", 400, rpc_error(nil, -32_700, "parse error"))
      end
      unless msg.is_a?(Hash)
        return rejected(env, scope, "(batch)", "batch_not_supported", 200,
                        rpc_error(nil, -32_600, "batches are not supported"))
      end
      return [202, {}, []] unless msg.key?("id") # notification / response: not logged

      board = msg["method"] == "tools/call" && msg["params"].is_a?(Hash) && board_tool?(msg["params"]["name"])
      json(200, @call_log.record(scope: scope, msg: msg, board: board, errors: env["rack.errors"], known: method(:known?)) {
 run(msg, scope: scope) })
    rescue McpCallLog::Failed => e
      json(200, rpc_error(msg.is_a?(Hash) ? msg["id"] : nil, -32_603, e.message))
    end

    METHODS = %w[initialize ping tools/list tools/call].freeze

    # what the call log may store of a client-chosen string: a method this server handles, a tool in its catalogue
    # (every scope's: the definitions of tools_for), a project the scanner tracks
    def known?(kind, value)
      case kind
      when :method then METHODS.include?(value)
      when :tool then tools_for(:board).any? { |t| t[:name].to_s == value }
      when :project then !store.project(Kanban.root_slug(value)).nil? # a sub-board's slug names its root project
      else raise ArgumentError, "unknown kind #{kind.inspect}"
      end
    end

    # a request answered after auth that is no JSON-RPC call (a parse error, a batch): logged as an rpc_error too
    def rejected(env, scope, method, kind, status, response)
      json(status, @call_log.record(scope: scope, msg: { "method" => method }, board: false,
                                    errors: env["rack.errors"], known: ->(_kind, _value) {
 true }) { [response, "rpc_error", kind] })
    end

    # scope: :operator (MCP_TOKEN: no kanban_* tool), :board (MCP_BOARD_TOKEN: every tool) or :report
    # (MCP_REPORT_TOKEN: REPORT_TOOLS only)
    # → [the JSON-RPC response, its outcome for the call log (ok | tool_error | refused | rpc_error), the error KIND for it:
    # the exception class name or method_not_found — never a message, which may quote an argument]
    def run(msg, scope:)
      raise ArgumentError, "unknown scope #{scope.inspect}" unless SCOPES.include?(scope)

      id = msg["id"]
      case msg["method"]
      when "initialize" then [initialize_result(id, msg, scope), "ok", nil]
      when "ping" then [result(id, {}), "ok", nil]
      when "tools/list" then [result(id, tools: tools_for(scope)), "ok", nil]
      when "tools/call" then invalid_params?(msg) ? invalid_params(id) : run_tool(id, msg, scope)
      else
        [rpc_error(id, -32_601, "method not found: #{msg['method']}"), "rpc_error", "method_not_found"]
      end
    end

    # tools/call's params (and its arguments, when given) are JSON objects
    def invalid_params?(msg)
      params = msg["params"]
      return false if params.nil?

      !params.is_a?(Hash) || !(params["arguments"].nil? || params["arguments"].is_a?(Hash))
    end

    def invalid_params(id) = [rpc_error(id, -32_602, "invalid params"), "rpc_error", "invalid_params"]

    def initialize_result(id, msg, scope)
      asked = msg.dig("params", "protocolVersion")
      result(id, protocolVersion: PROTOCOLS.include?(asked) ? asked : PROTOCOLS.first,
                 capabilities: { tools: { listChanged: false } }, serverInfo: INFO,
                 instructions: instructions(scope))
    end

    def run_tool(id, msg, scope)
      name = msg.dig("params", "name")
      args = msg.dig("params", "arguments") || {}
      refuse_scope!(name, scope)
      text = call_tool(name, args)
      [result(id, content: [{ type: "text", text: text }], isError: false), "ok", nil]
    rescue ScopeRefused => e
      [tool_error(id, e), "refused", e.class.name]
    rescue ToolError, ArgumentError, KeyError, Date::Error, Config::Invalid => e
      [tool_error(id, e), "tool_error", e.class.name]
    end

    def refuse_scope!(name, scope)
      if scope == :report && !REPORT_TOOLS.include?(name)
        raise ScopeRefused, "#{name} is not open to the daily report's token (MCP_REPORT_TOKEN: #{REPORT_TOOLS.join(', ')})"
      end
      raise ScopeRefused, "#{name}: no such tool" if scope == :operator && board_tool?(name)
    end

    def tool_error(id, e) = result(id, content: [{ type: "text", text: "error: #{e.message}" }], isError: true)

    def call_tool(name, a)
      case name
      when "whats_new" then whats_new(day(a["date"]))
      when "daily_facts" then daily_facts(Integer(a.fetch("hours")), str!(a, "series"))
      when "list_projects" then list_projects(a)
      when "project" then project_facts(a)
      when "report_components" then ReportBlocks.catalog_markdown
      when "check_report" then check_report(a)
      when "github_network" then github_network(a)
      when "post_report" then post_report(a)
      when "list_reports" then list_reports(a)
      when "get_report" then get_report(a)
      when "add_note" then add_note(a)
      when "list_notes" then list_notes(a)
      when "scan_now" then scan_now
      when "daily_report_config" then daily_report_config
      when "kanban_spawn" then board_spawn(a)
      when "kanban_assign_worker" then board_assign(a)
      when "kanban_claim" then board_claim(a)
      when BOARD_AGENTS then board_view(a)
      else
        raise ToolError, "unknown tool: #{name}" unless kanban_tools.handles?(name)

        kanban_tools.call(name, a)
      end
    end

    def list_projects(a)
      rows = store.projects(own: a["own"])
      if a["active_days"]
        cut = now.to_i - (Integer(a["active_days"]) * 86_400)
        rows = rows.select { |p| p[:last_commit_at].to_i >= cut }
      end
      dump(rows.map { |p| project_row(p) })
    end

    def project_facts(a)
      p = store.project(a.fetch("slug")) or raise ToolError, "no project #{a['slug']}"
      dump(project: project_row(p),
           commits: store.commits(slug: p[:slug], limit: Integer(a["limit"] || 50)).map { |c| commit_row(c) },
           notes: store.notes(project_slug: p[:slug], limit: 20).map { |n| note_row(n) })
    end

    def check_report(a)
      md = str!(a, "body_markdown")
      html = Markdown.report(md, store)
      unknown = html.scan(%r{<span class="tl-repo unknown"[^>]*>([^<]+)</span>}).flatten.uniq.map { |s| CGI.unescapeHTML(s) }
      dump(broken: ReportBlocks.problems(md, Markdown.report_ctx(store)), untracked_repos: unknown,
           github_unverified: ReportBlocks.github_unverified(md, gh_data.db, login: github_login))
    end

    def github_network(a)
      # no git host connected: a state the model reads and says, never an error that sinks the report
      if github_login
        feed = GithubNetwork::Feed.call(gh_data, login: github_login, hours: Integer(a.fetch("hours")), now: now.to_i)
        dump(github_json(feed).merge(connected: true, block_markdown: GithubNetwork::Block.markdown(feed)))
      else
        dump(connected: false, reason: GitHosts.not_connected)
      end
    end

    def post_report(a)
      id = store.add_report(date: day(a["date"]).iso8601, title: str!(a, "title"),
                            body_md: str!(a, "body_markdown"), author: str!(a, "author"))
      dump(id: id)
    end

    def list_reports(a)
      reports = store.reports(limit: Integer(a["limit"] || 20), date: a["date"])
      dump(reports.map { |r| r.slice(:id, :date, :title, :author).merge(created_at: iso(r[:created_at])) })
    end

    def get_report(a)
      r = store.report(Integer(a.fetch("id"))) or raise ToolError, "no report #{a['id']}"
      "# #{r[:title]}\n_#{r[:date]} · #{r[:author]}_\n\n#{r[:body_md]}"
    end

    def add_note(a)
      slug = a["project"]
      raise ToolError, "no project #{slug}" if slug && !store.project(slug)

      dump(id: store.add_note(body: str!(a, "body"), author: str!(a, "author"), project_slug: slug))
    end

    def list_notes(a)
      notes = store.notes(project_slug: a.key?("project") ? a["project"] : :any, limit: Integer(a["limit"] || 50))
      dump(notes.map { |n| note_row(n) })
    end

    def scan_now
      t = Busyyaks::Clock.monotonic
      n = Scanner.new(config, store).run
      dump(repos: n, seconds: (Busyyaks::Clock.monotonic - t).round(1))
    end

    def daily_report_config
      # read fresh on every call (unless injected): a saved revision or an allowlist edit applies at the next tick
      state, out = DailyReportSettings.resolve(store.db, (@config || Config.load).daily_report_runners)
      dump(state == :ok ? { configured: true, config: out.to_h } : { configured: false, reason: out })
    end

    # kanban_spawn: the board's rule for which type works a card's column (BoardAgents) first, then the
    # engine starts the session — with the role, when one was asked — and busyyaks records what it started
    def board_spawn(a)
      ba = board_agents
      role, slug = ba.spawn!(a)
      out = Kanban.tools(sessions: @sessions, role: role).call("kanban_spawn", a.except("role"))
      ba.record!(session: JSON.parse(out).fetch("session"), slug: slug, type: a["type"].to_s, role: role)
      out
    rescue ProjectAgents::Invalid => e
      raise ToolError, e.message
    end

    def board_claim(a)
      board_agents.claim!(a)
      kanban_tools.call("kanban_claim", a)
    rescue ProjectAgents::Invalid => e
      raise ToolError, e.message
    end

    def board_view(a)
      dump(board_agents.view(str!(a, "project")))
    rescue ProjectAgents::Invalid => e
      raise ToolError, e.message
    end

    def board_assign(a)
      board_agents.assign!(a)
      kanban_tools.call("kanban_assign_worker", a)
    rescue ProjectAgents::Invalid => e
      raise ToolError, e.message
    end

    def board_agents
      st = Kanban.default
      BoardAgents.new(store: st, projects: ->(slug) { store.project(Kanban.root_slug(slug)) },
                      revision: Kanban.revision_of(st.config), db: store.db)
    end

    def whats_new(date)
      from = Time.new(date.year, date.month, date.day).to_i
      to = from + 86_400
      commits = store.commits(since: from, limit: 2000).select { |c| c[:committed_at] < to }
      by_repo = commits.group_by { |c| c[:project_slug] }.map do |slug, cs|
        { repo: slug, commits: cs.size, mine: cs.count { |c| c[:mine] },
          subjects: cs.first(15).map { |c| "#{c[:sha][0, 9]} #{c[:subject]}" }, }
      end.sort_by { |r| -r[:commits] }
      pending = store.projects.select { |p| p[:dirty].positive? || p[:unpushed].to_i.positive? }
                     .map { |p| { repo: p[:slug], dirty: p[:dirty], unpushed: p[:unpushed] } }
      scan = store.last_scan
      dump(date: date.iso8601,
           reports: store.reports(date: date.iso8601).map do |r|
             { id: r[:id], title: r[:title], author: r[:author], body_markdown: r[:body_md] }
           end,
           commits_by_repo: by_repo,
           pending_work: pending,
           last_scan: ScanFreshness.json(scan, interval: @scan_interval.call, now: now))
    end

    def daily_facts(hours, series)
      raise ToolError, "hours must be 1..168, got #{hours}" unless (1..168).cover?(hours)

      to = now.to_i
      from = to - (hours * 3600)
      commits = store.commits(since: from - (hours * 3600), limit: 1_000_000).select { |c| c[:committed_at] <= to }
      cur, prev = commits.partition { |c| c[:committed_at] >= from }
      prev_by = prev.group_by { |c| c[:project_slug] }
      repos = cur.group_by { |c| c[:project_slug] }.map { |slug, cs| repo_facts(slug, cs, prev_by[slug] || []) }
                 .sort_by { |r| -r[:commits] }
      projects = store.projects
      before = store.reports(limit: 50).find do |r|
        r[:created_at] <= to && r[:title].start_with?(series) && !r[:title].match?(NOT_A_REPORT)
      end
      scan = store.last_scan
      dump(window: { from: iso(from), to: iso(to), hours: hours },
           totals: { commits: cur.size, mine: cur.count { |c| c[:mine] }, repos_active: repos.size },
           previous_window: { commits: prev.size, mine: prev.count { |c| c[:mine] }, repos_active: prev_by.size },
           repos: repos,
           pending: pending_facts(projects, to - (7 * 86_400)),
           **board_facts(Kanban.with_sub_boards(projects).map { |p| p[:slug] }),
           previous_report: before && { id: before[:id], title: before[:title], created_at: iso(before[:created_at]),
                                        figures: ReportBlocks.digest(before[:body_md], Markdown.report_ctx(store))[:figures], },
           last_scan: ScanFreshness.json(scan, interval: @scan_interval.call, now: now))
    end

    # Lines changed by exactly these commits, computed here so the report model never adds numbers up:
    # {files, add, del, top, binary, commits} (top = the 4 busiest top-level dirs by lines; commits = per commit its
    # short sha and the first CHURN_PATHS_MAX paths it touched + how many more — what the daily report's children read to
    # flag migrations, removed routes, secrets, instead of running git on the host). A binary file counts as a file with
    # 0 lines; so does one larger than GIT_READ_MAX_BLOB_BYTES (never loaded) — `binary` says how many files that is.
    # Read by a GitRead child (libgit2, its limits; no git CLI). A read that fails (repo gone, sha missing, a limit) →
    # {error}, never a partial or guessed figure.
    def churn(path, shas, root: GitRead.mount)
      read = GitRead.call("churn", path: path, root: root, shas: shas)
      files = {}
      binary = Set.new
      add = del = 0
      read["files"].each do |f, a, d, bin, _big|
        files[f] = (files[f] || 0) + a + d
        add += a
        del += d
        binary << f if bin
      end
      dirs = files.each_with_object(Hash.new(0)) { |(f, n), acc| acc[f.include?("/") ? "#{f.split('/').first}/" : f] += n }
      { files: files.size, add: add, del: del, top: dirs.sort_by { |_, n| -n }.first(4).map(&:first), binary: binary.size,
        commits: read["commits"].map { |c| { sha: c["sha"][0, 9], paths: c["paths"].first(CHURN_PATHS_MAX),
                                              more: [c["paths"].size - CHURN_PATHS_MAX, 0].max, } }, }
    rescue GitRead::Failed => e
      { error: e.message[0, 300] }
    end

    private

    # one repo's commits of the window; prev = its commits of the window before
    def repo_facts(slug, cs, prev)
      # one order for subjects and churn.commits, stable on every database (same-second commits by sha)
      cs = cs.sort_by { |c| [c[:committed_at], c[:sha]] }
      p = store.project(slug)
      { repo: slug, own: p && p[:own], branch: p && p[:branch],
        detached_sha: p && p[:detached_sha], upstream: p && !p[:unpushed].nil?, commits: cs.size,
        prev: prev.size, mine: cs.count { |c| c[:mine] }, dirty: p && p[:dirty], unpushed: p && p[:unpushed],
        dirty_paths: p && p[:dirty_paths] && JSON.parse(p[:dirty_paths]),
        subjects: cs.map { |c| "#{c[:sha][0, 9]} #{c[:subject]}" },
        churn: p ? churn(p[:path], cs.map { |c| c[:sha] }) : { error: "project #{slug} not in the store" }, }
    end

    def pending_facts(projects, week)
      dirty = projects.select { |p| p[:dirty].positive? }
      unpushed = projects.select { |p| p[:unpushed].to_i.positive? }
      no_up = projects.select { |p| p[:own] && p[:unpushed].nil? && p[:last_commit_at].to_i >= week }
      { dirty_files: dirty.sum { |p| p[:dirty] }, dirty_repos: dirty.size,
        unpushed_commits: unpushed.sum { |p| p[:unpushed] }, unpushed_repos: unpushed.size,
        no_upstream_active_own: no_up.map { |p| p[:slug] },
        top: (dirty | unpushed).sort_by { |p| -(p[:dirty] + p[:unpushed].to_i) }.first(10)
                               .map { |p| { repo: p[:slug], dirty: p[:dirty], unpushed: p[:unpushed] } }, }
    end

    # the boards' lists for the daily report. The two "needs you" ones: the cards flagged needs_operator (an agent's open
    # question, in whatever column) and the cards in the boards' gate columns (a check); a card only blocked_external
    # waits for the world, not for the operator: its own list, never "needs you"
    def board_facts(slugs)
      kanban = Kanban.default
      w = kanban.waiting_cards(slugs)
      asks, checks, quiet = waiting_lists(kanban, w)
      { human_input: asks.map { |c| question_fact(c) }, human_check: checks.map { |c| check_fact(c) },
        # work cards with no progress for 3 × progress_watch.stale_minutes: they wait for the operator
        no_progress: quiet.map { |c| quiet_fact(c) },
        # gate cards whose Approve would not pass now: waiting for CI, not for the operator
        waiting_for_ci: w.held.values.flatten.map { |c| held_fact(c) },
        blocked_external: w.external.values.flatten.map { |c| external_fact(c) },
        # gate cards the operator approved that their agent carries on: waiting for the agent
        approved: w.approved.values.flatten.map { |c| approved_fact(c, kanban, w.boards) },
        # gate cards the operator acknowledged (card #907): they chose to wait — not waiting for them, never human_check
        acknowledged: w.acknowledged.values.flatten.map { |c| acknowledged_fact(c) },
        kanban_columns: column_counts(kanban, slugs), }
    end

    # → [cards with an open question, cards in a gate, cards with no progress]
    def waiting_lists(kanban, w)
      asks = []
      checks = []
      quiet = []
      w.by_slug.each do |slug, cs|
        cs.each do |c|
          if kanban.needs_operator?(c) then asks << c
          elsif w.boards[slug].gate?(c[:column]) then checks << c
          elsif c[:progress_stale] then quiet << c # the progress watch's last step
          end
        end
      end
      [asks, checks, quiet]
    end

    # The repo a card is attributed to: its ROOT project, and the sub-board it sits on when it is a sub-card.
    def repo_of(c)
      root = Kanban.root_slug(c[:project_slug])
      root == c[:project_slug] ? { repo: root } : { repo: root, sub_board: c[:project_slug] }
    end

    def question_fact(c)
      { card: c[:id], **repo_of(c), title: c[:title], column: c[:column_label], since: iso(c[:since]),
        assignee: c[:assignee], owner_session: c[:owner_session],
        needs_operator: !c[:asked_at].nil?, question: c[:question],
        options: c[:question_options] && JSON.parse(c[:question_options]), asked_by: c[:asked_by],
        asked: iso(c[:asked_at]),
        blocked: c[:blocked_at] && { reason: c[:blocked_reason], url: c[:blocked_url], by: c[:blocked_author],
                                     at: iso(c[:blocked_at]), }, }
    end

    def check_fact(c)
      { card: c[:id], **repo_of(c), title: c[:title], since: iso(c[:since]), assignee: c[:assignee],
        priority: c[:priority], comments: c[:comments], }
    end

    def quiet_fact(c)
      { card: c[:id], **repo_of(c), title: c[:title], column: c[:column_label], since: iso(c[:since]),
        reason: c[:progress_stale], owner_session: c[:owner_session], }
    end

    def held_fact(c)
      { card: c[:id], **repo_of(c), title: c[:title], column: c[:column_label], hold: c[:gate_hold],
        owner_session: c[:owner_session], }
    end

    def approved_fact(c, kanban, boards)
      on = kanban.carried_on_json(c, boards[c[:project_slug]])
      { card: c[:id], **repo_of(c), title: c[:title], column: c[:column_label],
        approved: iso(c[:approved_at]), approved_by: c[:approved_by], owner_session: c[:owner_session],
        next: on.fetch(:next_label), final: on.fetch(:final), }
    end

    def acknowledged_fact(c)
      { card: c[:id], repo: c[:project_slug], title: c[:title], column: c[:column_label], since: iso(c[:ack_at]),
        by: c[:ack_by], }
    end

    def external_fact(c)
      { card: c[:id], **repo_of(c), title: c[:title], column: c[:column_label], since: iso(c[:since]),
        reason: c[:blocked_reason], url: c[:blocked_url], by: c[:blocked_author], owner_session: c[:owner_session], }
    end

    def column_counts(kanban, slugs)
      kanban.counts(slugs: slugs).each_with_object(Hash.new(0)) do |(slug, cols), acc|
        b = kanban.board_of(slug)
        cols.each { |k, n| acc[b.label(k)] += n }
      end
    end

    def store = (@store ||= Store.default)
    # The vendored engine's MCP tools, worded for config/kanban.yml; `sessions` = the launcher's live tmux names.
    def kanban_tools = Kanban.tools(sessions: @sessions)
    def config = (@config ||= Config.load)
    def now = @clock.call
    def day(s) = s.nil? || s.empty? ? now.to_date : Date.iso8601(s)
    def iso(ts) = ts && Time.at(ts).iso8601
    def dump(obj) = JSON.pretty_generate(obj)

    def str!(a, key)
      v = a[key]
      raise ToolError, "#{key} is required" unless v.is_a?(String) && !v.strip.empty?

      v
    end

    def project_row(p)
      { slug: p[:slug], path: p[:path], own: p[:own], branch: p[:branch], detached_sha: p[:detached_sha],
        remote: p[:remote],
        last_commit: iso(p[:last_commit_at]), commits_window: p[:commits_window], mine_window: p[:mine_window],
        dirty: p[:dirty], unpushed: p[:unpushed], }
    end

    def gh_data = (@gh_data ||= GithubNetwork::Data.default)
    # the connected GitHub account, read at each call (Settings → Git hosts): nil = none connected
    def github_login = GitHosts.github_login(gh_data.db)

    # the feed with every timestamp as ISO 8601 (the model reads it)
    def github_json(feed)
      st = feed[:status]
      { window: { hours: feed[:window][:hours], from: iso(feed[:window][:from]), to: iso(feed[:window][:to]) },
        login: feed[:login],
        status: st.merge(%i[last_run_at last_ok_at running_since rate_reset follows_since].to_h { |k| [k, iso(st[k])] }),
        followees: feed[:followees].size,
        repos: feed[:repos].map do |r|
          r.slice(:repo, :url, :description, :language, :stars, :topics, :starred_by)
           .merge(starred_at: r[:starred_at].map { |t| iso(t) }, stars_as_of: iso(r[:fetched_at]))
        end,
        people: feed[:people].map do |p|
          p.slice(:login, :name, :bio, :followers, :followed_by, :you_follow)
           .merge(first_seen_at: iso(p[:first_seen_at]))
        end,
        feed: feed_json(feed[:feed]), }
    end

    def feed_json(f)
      st = f[:status]
      { status: st.merge(%i[last_run_at last_ok_at since gap_at].to_h { |k| [k, iso(st[k])] }),
        total: f[:total], counts: f[:counts],
        items: f[:items].map do |i|
          i.except(:avatar, :type).merge(at: iso(i[:at])).tap { |h| h[:card] = h[:card].except(:avatar) if h[:card] }
        end,
        pushes: f[:pushes].map { |x| x.except(:avatars).merge(last_at: iso(x[:last_at])) },
        by_repo: f[:by_repo].map { |r| r.merge(last_at: iso(r[:last_at])) },
        activity: f[:activity], stars_covered: f[:stars_covered], }
    end

    def commit_row(c)
      { sha: c[:sha][0, 9], at: iso(c[:committed_at]), author: c[:author], mine: c[:mine], subject: c[:subject] }
    end

    def note_row(n) = { id: n[:id], project: n[:project_slug], at: iso(n[:created_at]), author: n[:author], body: n[:body] }

    # The server's instructions reach EVERY session that has this MCP — a terminal `claude` the operator started by
    # hand too. They never carry the board's agent rules (the engine's Tools#instructions): those reach only the
    # sessions busyyaks launches, through the busyyaks skill (skills/busyyaks/core). The report token's client is
    # told only about what it may call.
    def instructions(scope)
      head = "Busyyaks: the operator's projects, daily reports and notes. Start with whats_new."
      case scope
      when :report then "#{head} This token reaches the daily report's tools only: #{REPORT_TOOLS.join(', ')}."
      when :board then "#{head} #{BOARD_NOTE}"
      when :operator then head
      else raise ArgumentError, "unknown scope #{scope.inspect}"
      end
    end

    # The board's tools (every kanban_*): a session busyyaks launches gets them through its own per-launch MCP config
    # (MCP_BOARD_TOKEN); the operator's terminal sessions (MCP_TOKEN) never see them — a session busyyaks did not
    # start has no idea of the board (2026-11-24).
    def board_tool?(name) = name.to_s.start_with?("kanban_") || name == BOARD_AGENTS

    SCOPES = %i[operator board report].freeze

    def tools_for(scope)
      raise ArgumentError, "unknown scope #{scope.inspect}" unless SCOPES.include?(scope)

      all = TOOLS + kanban_tools.definitions.map { |t| t[:name] == "kanban_spawn" ? spawn_with_role(t) : t } +
            [BOARD_AGENTS_TOOL]
      case scope
      when :report then all.select { |t| REPORT_TOOLS.include?(t[:name].to_s) }
      when :operator then all.reject { |t| board_tool?(t[:name]) }
      else all
      end
    end

    # the bearer's scope: :operator, :board, :report, or nil (refused). Every token is compared, always, in constant
    # time.
    def scope_of(header)
      given = header.delete_prefix("Bearer ")
      return nil if given.empty? || given == header

      hits = { operator: @token, board: @board_token, report: @report_token }
             .map { |scope, t| [scope, Rack::Utils.secure_compare(given, t)] }
      hits.find { |_, hit| hit }&.first
    end

    # One line per refused request on the Rack error stream (puma → the container log): when, from where, why — never
    # the header's value, so neither a wrong token nor a near-miss of the real one is ever written down.
    def log_refused(env)
      header = env["HTTP_AUTHORIZATION"].to_s
      why = if header.empty? then "no Authorization header"
            elsif !header.start_with?("Bearer ") then "not a Bearer Authorization header"
            else "wrong bearer token"
            end
      env["rack.errors"].puts("#{@clock.call.utc.iso8601} mcp 401 #{why} from #{env['REMOTE_ADDR']} " \
                              "#{env['REQUEST_METHOD']} #{env['PATH_INFO']}")
    end

    def result(id, res) = { jsonrpc: "2.0", id: id, result: res }
    def rpc_error(id, code, message) = { jsonrpc: "2.0", id: id, error: { code: code, message: message } }
    def json(status, body) = [status, { "content-type" => "application/json" }, [JSON.generate(body)]]
    def plain(status, text) = [status, { "content-type" => "text/plain" }, [text]]
  end
end
