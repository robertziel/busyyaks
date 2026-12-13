# frozen_string_literal: true

# The kanban engine is the vendored agents_kanban (vendor/agents_kanban, pinned in its VENDOR.md). This file holds
# NO board logic: it loads busyyaks's host config once (config/kanban.yml; the boards themselves are rows the engine
# keeps per project, seeded by migration 20261116000000), applies the deployment's env
# (ATTACHMENTS_DIR, ATTACHMENT_MAX_BYTES, ATTACHMENT_TYPES) and hands the engine its ports — the Hanami DB connection,
# the projects table as the boards, the launcher socket as delivery. test/unit/no_kanban_code_test.rb fails when
# engine code grows back here.
require "monitor"
require "uri"
require_relative "../../vendor/agents_kanban/ruby/lib/agents_kanban"
require_relative "agent_settings"
require_relative "launcher_client"
require_relative "store"
require_relative "ci_checks"
require_relative "pr_states"
require_relative "dashboard_url"
require_relative "git_port"
require_relative "session_git"
require_relative "clock"
require_relative "runtime_settings"
require_relative "project_models"

module Busyyaks
  module Kanban
    Invalid = AgentsKanban::Invalid
    Denied = AgentsKanban::Denied
    # the newest agent settings revision is refused by the engine (a type that runs under no lead, …): every
    # caller of `config` fails with this reason — never an older revision instead
    class Unrunnable < StandardError; end
    # the host config file: KANBAN_CONFIG (compose: /app/config/kanban.yml, the deployment's copy of config/kanban.example.yml;
    # the test suite: the example itself). Required — no default path.
    CONFIG_PATH = ENV.fetch("KANBAN_CONFIG")
    # Backlog.md statuses (lower-case) → column TYPES (like every other rule): a task lands on the project's board's
    # first column of that type; a board the operator edited that has no column of the type shows the task as an error
    # ("status X maps to type review but this board has no review column"), never a guess, never a refused board read.
    # Drafts are always the first column. "Human input" is no column since workflow v3 (a flag on a card): a task with
    # that status is reported as unmapped, never placed.
    BACKLOG_STATUS_MAP = {
      "backlog" => "parked", "draft" => "parked",
      "to do" => "queued", "todo" => "queued",
      "in progress" => "working", "doing" => "working",
      "qa" => "review", "review" => "review", "in review" => "review",
      "human check" => "gate", "ready to merge" => "gate", "ready" => "gate",
      "done" => "done", "merged" => "done",
    }.freeze

    # The memos below are built on first use, which may be on any Puma / notifier thread; the first caller builds
    # each one, the others wait for it. A Monitor: `markdown` reads `config` while it holds the lock.
    MEMO = Monitor.new
    # each host config `config` built → the {id, doc} revision it was built from; the key is weak (a config nobody
    # holds any more goes), the value strong (a WeakMap would collect the revision while its config is still in use)
    REVISIONS = ObjectSpace::WeakKeyMap.new

    module_function

    # The host config FILE (without launchers / agent_types, which are revisions in the database: AgentSettings), read once.
    def file_config = MEMO.synchronize { @file_config ||= AgentSettings.file_hash(CONFIG_PATH) }

    # Boot: the file must load on the engine with a valid agent part (the repo template's, only to validate the file's
    # own keys — the running config is always the database's revision: `config`), and its `theme` must map every
    # board token. No database is touched here, so `hanami db migrate` boots before the agent_settings table exists.
    def check_file!
      check_theme!(file_config)
      AgentSettings.host(file_config, AgentSettings.template)
    end

    # The board's --ak-* tokens = what the VENDORED engine's kanban.css declares in its `.ak-root { … }` rules — every
    # one, at any indent (the light defaults and the prefers-color-scheme: dark set inside @media); a rule for a
    # descendant (`.ak-root .kb-card`) declares none. Read from the file, never a list kept here; a file in which none
    # is found is refused (a parse that finds nothing must not pass every theme).
    ENGINE_CSS = File.expand_path("../../frontend/src/vendor/agents_kanban/styles/kanban.css", __dir__)
    def engine_tokens(css = File.read(ENGINE_CSS))
      blocks = css.scan(/^[ \t]*\.ak-root[ \t]*\{([^}]*)\}/).flatten
      tokens = blocks.flat_map { |b| b.scan(/(--ak-[a-z0-9-]+)\s*:/).flatten }.uniq.sort
      raise AgentsKanban::ConfigError, "#{ENGINE_CSS}: no --ak-* token declared in a .ak-root rule" if tokens.empty?

      tokens
    end

    # A token the theme leaves out would show the engine's built-in colour instead of this deployment's
    # skin — so every one is mapped, or the boot is refused naming the missing ones.
    def check_theme!(hash, tokens: engine_tokens)
      theme = hash["theme"]
      raise AgentsKanban::ConfigError, "#{CONFIG_PATH}: theme must map the board's --ak-* tokens" unless theme.is_a?(Hash)

      missing = tokens - theme.keys
      return if missing.empty?

      raise AgentsKanban::ConfigError,
            "#{CONFIG_PATH}: theme maps no value for #{missing.join(', ')} — every --ak-* token the vendored engine's " \
            "kanban.css declares needs one (config/kanban.example.yml maps them all)"
    end

    # The origin a person's picture comes from (the host config's `avatar_url`) — the one image host the CSP
    # adds for it; nil = avatar_url null (initials only, no request leaves the page). The engine validated the template.
    def avatar_origin
      url = check_file!.avatar_url or return nil
      u = URI(url.sub("{sha256}", "0"))
      "#{u.scheme}://#{u.host}#{":#{u.port}" unless u.port == u.default_port}"
    end

    # The engine's host config = the file + the newest agent settings revision. Rebuilt when a newer revision is saved
    # (one indexed max(id) per call), so web, mcp and the notifier run what Settings saved without a restart.
    def config(conn = db)
      rev = AgentSettings.current_id(conn)
      MEMO.synchronize do
        if @config.nil? || @config_rev != rev
          cur = AgentSettings.current(conn)
          @config = begin
            AgentSettings.host(file_config, cur[:doc])
          rescue AgentsKanban::ConfigError, AgentsKanban::Invalid => e
            raise Unrunnable, "agent settings revision #{cur[:id]} does not run: #{e.message} — save a fixed one on " \
                              "Settings → Agents & launchers"
          end
          @config_rev = cur[:id]
          REVISIONS[@config] = { id: cur[:id], doc: cur[:doc] }.freeze
        end
        @config
      end
    end

    # {id, doc} of the revision `config` was built from.
    def config_revision(conn = db) = revision_of(config(conn))

    # {id, doc} of the revision a host config (a store's, an api's) was built from — what a launch planned on that
    # config hands bin/launcher (which rebuilds the same config from it and checks every command against the host
    # allowlist), so a revision saved between the plan and the start never runs under the plan's registration.
    def revision_of(cfg)
      MEMO.synchronize { REVISIONS[cfg] } or raise ArgumentError, "no agent settings revision recorded for this config"
    end

    def markdown
      MEMO.synchronize { @markdown ||= AgentsKanban::Markdown.new(attachment_url_prefix: file_config["attachment_url_prefix"]) }
    end
    def db = Hanami.app["db.gateway"].connection

    # The attachment policy from the deployment's env — required, validated at boot (config/app.rb), never a default.
    def policy
      MEMO.synchronize do
        @policy ||= AgentsKanban::AttachmentPolicy.new(max_bytes: ENV.fetch("ATTACHMENT_MAX_BYTES"),
                                                       types: ENV.fetch("ATTACHMENT_TYPES"),
                                                       max_bytes_name: "ATTACHMENT_MAX_BYTES", types_name: "ATTACHMENT_TYPES")
      end
    end

    # Forgets the memoised policy: the next read takes the env as it is then (a test that sets its own).
    def reset_policy! = MEMO.synchronize { @policy = nil }

    # A store over the app's connection (or any Sequel db, with a settable clock — tests).
    def store(conn = db, clock: -> { Busyyaks::Clock.epoch })
      boards = ->(slug) { conn[:projects].where(slug: slug.to_s).any? }
      AgentsKanban::Store.new(conn, config: config(conn), markdown: markdown, clock: clock, boards: boards,
                              ci: ci_port(conn, clock: clock), # the gates' requires_green_ci
                              prs: pr_roles(conn))
    end

    # The engine's prs: port: the PR roles of a card, from its project's enrolment and every enrolled
    # project's repos (a card may change several: busyyaks and the engine it vendors).
    def pr_roles(conn = db)
      PrStates::Roles.new(projects: ->(slug) { conn[:projects].where(slug: root_slug(slug)).first },
                          enrolled: -> { conn[:projects].exclude(local_mode: nil).order(:slug).all },
                          hosts: -> { GitHosts.hosts(conn) })
    end

    def default = store

    def attachments(st = default) = AgentsKanban::Attachments.new(st, root: ENV.fetch("ATTACHMENTS_DIR"), policy: policy)
    # The project a board slug belongs to: a sub-board's slug (`<project>~<card id>`) names its ROOT project — its
    # repo, links, sessions, PR roles and CI are the project's. A host with sub_boards off answers the slug as it is.
    def root_slug(slug)
      sep = sub_separator
      sep ? slug.to_s.split(sep, 2).first.to_s : slug.to_s
    end

    # config/kanban.yml sub_boards' separator (nil = sub-boards off). The key is required (KeyError when missing).
    def sub_separator = file_config.fetch("sub_boards")&.fetch("separator")

    def project(slug) = Store.default.project(root_slug(slug))

    # The project rows plus a `{slug:}` row for each sub-board of each: the lists that ask the engine for every board's cards
    # (the waiting widget, the agents' owned cards, the daily report) must include the sub-boards, whose cards wait for the
    # operator like any other. A host with sub_boards off adds none.
    def with_sub_boards(projects, st = default)
      projects + projects.flat_map { |p| st.sub_slugs_of(p[:slug]).map { |s| { slug: s } } }
    end

    # ->(slug) { the git branch a sub-board's sub-PRs target (boards.branch, set by the split), nil = not a sub-board }: the
    # base every PR of a sub-board's card must have, on every side
    def sub_branch(conn) = ->(slug) { conn[:boards].where(project_slug: slug.to_s).exclude(branch: nil).get(:branch) }
    def backlog(project, board) = AgentsKanban::BacklogMd.read(project[:path], board: board, status_map: BACKLOG_STATUS_MAP)
    def backlog_md?(path) = AgentsKanban::BacklogMd.present?(path)

    # Seconds a session the board launched counts as running before tmux lists it = the watchdog grace (one value,
    # Settings → Runtime watchdog_grace_seconds, read per use).
    def grace(conn = db) = RuntimeSettings.get(conn)[:watchdog_grace_seconds]

    # The MCP tools (agents). sessions: live tmux session names, the launcher's `sessions` op by default. role: the
    # project role a kanban_spawn through these tools starts (BoardAgents), nil = none.
    def tools(st = default, sessions: nil, role: nil)
      AgentsKanban::Tools.new(store: st, attachments: attachments(st), projects: method(:project), backlog: method(:backlog),
                              sessions: sessions || -> { LauncherClient.session_names }, grace: grace(st.db),
                              card_url: ->(slug, id) { card_url(slug, id) }, # each card's `url` (Links rule)
                              # kanban_spawn (the lead starts a worker): the same LAUNCH port as the Launch bar
                              launcher: LauncherClient::LaunchPort.new(revision_of(st.config), models: models_port(st.db),
                                                                                                role: role))
    end

    # slug → the project's model overrides revision a launch carries, read at each start
    def models_port(conn) = ->(slug) { ProjectModels.revision(conn, slug) }

    # config/kanban.yml session_boards' slug prefix (nil = session boards off).
    # The key is required (KeyError when missing); null = off.
    def session_prefix = file_config.fetch("session_boards")&.fetch("slug_prefix")

    # The SPA path of a card: its project's board, or — a session board's card — the /session-boards page.
    def card_path(slug, id)
      pre = session_prefix
      return DashboardUrl.session_card_path(slug.to_s.delete_prefix(pre), id) if pre && slug.to_s.start_with?(pre)

      DashboardUrl.card_path(slug, id, sub_separator: sub_separator)
    end

    def card_url(slug, id) = "#{DashboardUrl.origin}#{card_path(slug, id)}"

    # The engine's operator API with the session ports (launches / launch / sessions): live names from the launcher's
    # `sessions` op, starts through its `name` + `launch` ops (LauncherClient::LaunchPort). Extras are the caller's.
    def api(st = default, **extras)
      AgentsKanban::Api.new(store: st, attachments: attachments(st), markdown: markdown, projects: method(:project),
                            backlog: method(:backlog),
                            sessions: -> { LauncherClient.session_names },
                            launcher: LauncherClient::LaunchPort.new(revision_of(st.config), models: models_port(st.db)),
                            grace: grace(st.db),
                            press: ->(**kw) { LauncherClient.answer(**kw) }, **extras)
    end

    # The notifier: deliver + watch. It starts NO session (lead-first boards): the lead takes ownerless cards
    # and starts its workers with kanban_spawn; a lead that is gone is on the waiting list, never relaunched.
    def notifier(grace: self.grace)
      st = default
      AgentsKanban::Notifier.new(st, client: LauncherClient, grace: grace, ci: ci_port(st.db))
    end

    # Card #511: the cards the operator can Approve whose step reads a request the github service no longer polls
    # (CiChecks.stale_gates) — the notifier's gate guard after each watch pass, and /github.
    # Each with `path` = the card's page.
    def stale_gates(st = default)
      CiChecks.stale_gates(st, ci_port(st.db)).map { |g| g.merge(path: card_path(g[:project], g[:card])) }
    end

    # The CI poll interval (Settings → Runtime github_ci_interval_seconds) and its request window
    # (CiChecks.wanted_for), in seconds. The notifier's watch pass fits inside the window: RuntimeSettings refuses a
    # revision where it does not (watch_fits!), so no reader checks it again.
    def ci_interval(conn = db) = RuntimeSettings.get(conn)[:github_ci_interval_seconds]
    def ci_window(conn = db) = CiChecks.wanted_for(ci_interval(conn))

    # The idle watch's CI port: PR check status the github service polled (the token never leaves that service), the owner
    # branch and its last commit read here (SessionGit: the launcher names the session's dir, a GitRead child reads it).
    # An answer older than 3 poll intervals is Unavailable.
    # interval: the CI poll interval (Settings → Runtime) — given only where the runtime_settings table is not there yet
    # (test/unit/migrations_test.rb runs the store on a schema before its migration)
    def ci_port(conn = db, clock: -> { Busyyaks::Clock.epoch }, interval: ci_interval(conn))
      CiChecks::Port.new(db: conn, projects: ->(slug) { conn[:projects].where(slug: root_slug(slug)).first },
                         approvals: ->(slug) { CiChecks.steps(store(conn, clock: clock).board_of(slug)) },
                         launcher: SessionGit, sub_branch: sub_branch(conn),
                         stale_after: 3 * interval, wanted_for: CiChecks.wanted_for(interval), clock: clock)
    end

    # the PR flags on a card's links — PR state the github service polled, same freshness rule as ci_port; the card's
    # own PRs are the ones assigned to it (PrStates.assigned).
    def pr_flags(conn = db)
      interval = ci_interval(conn)
      PrStates::Flags.new(PrStates::Reader.new(db: conn, stale_after: 3 * interval, wanted_for: PrStates.wanted_for(interval)),
                          enrolled: -> { conn[:projects].exclude(local_mode: nil).order(:slug).all },
                          hosts: -> { GitHosts.hosts(conn) }, sub_branch: sub_branch(conn))
    end

    # CardLinks' `git:` port (one per process: its files_at answers are kept per scan). No git in this process.
    def git_port = MEMO.synchronize { @git_port ||= GitPort.new(root: GitRead.mount) }

    # The template board's column labels for busyyaks's own readers (search): {key => label}. A card's own board may
    # differ — readers that have the card's project ask the engine for its board (Store#board_of).
    def columns = default.board_template.labels
  end
end
