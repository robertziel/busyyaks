# AGENTS.md

busyyaks — an operator dashboard and MCP server over every git repo on one machine, plus one kanban board per repo
that coding-agent sessions work. Ruby (Hanami 3.0, Sequel) + a React/TypeScript SPA, everything run in Docker.

This file is the repo's conventions for any coding agent (Codex, Hermes, Claude Code, a human). It holds no board
workflow: how a session busyyaks launches works its cards is in `skills/busyyaks/`, handed to that session only.

## Contracts

The code is the contract; it is pinned in these places, and a change to one edits its pin in the same change.

| what | pinned by |
|---|---|
| the kanban engine (store, workflow, gates, `kanban_*` MCP tools, notifier, React board) | `vendor/agents_kanban/SPEC.md` — a vendored copy, never edited here (§ Vendored code) |
| the board's HTTP API | `docs/API-kanban.md` + `test/integration/kanban_api_test.rb` |
| the panel's MCP tools | `lib/busyyaks/mcp_server.rb` (names, schemas, descriptions) + `test/unit/mcp_*_test.rb` |
| every setting | `.env.example` (env) · `config/busyyaks.example.yml` · `config/kanban.example.yml` — one place per value |
| settings kept in the database (agents & launchers, runtime, daily report, dictation, appearance, page layouts) | each its `Busyyaks::*Settings` class: the validator, revisions (newest = current), a `bin/<name>-settings show \| import` |
| the database schema | `config/db/migrate/` — each engine step pinned (`Schema.migrate!(to: N)`), replayed by `test/unit/migrations_test.rb` |
| the skills a launched session gets | `skills/busyyaks/` (core, `agents/<type>.md`, on-demand `<name>/SKILL.md`), validated by `lib/busyyaks/skills.rb` |
| a project's own agent rules | `<repo>/.busyyaks/` — `workflow.yml`, `agents.yml`, `skills/` (read by the launcher, written only by the writer) |
| the UI's words | `frontend/src/i18n/<area>/<locale>.ts`, English = the shape; `catalogues.test.ts` fails a missing / extra key |

Rules pinned by a test of their own (read the test before you argue with it):

| rule | test |
|---|---|
| no kanban code outside `vendor/` | `test/unit/no_kanban_code_test.rb` |
| no git CLI and no libgit2 in a long-lived service: every repo read is one `bin/git-read` child | `test/unit/no_git_spawn_test.rb` |
| time only through `Busyyaks::Clock`; a test never sleeps | `test/unit/no_real_clock_test.rb` |
| no busyyaks rule in a file a CLI loads by itself; nothing registered user-wide | `test/unit/no_global_skill_test.rb` (+ `test/support/auto_loaded.rb`) |
| the compose services, their mounts and users | `test/unit/compose_test.rb` |
| a page stylesheet uses skin tokens only | `frontend/src/lib/*Css.test.ts` |
| no stylesheet tests `:hover` / `:active` on every element where a finger can touch the screen | `frontend/src/lib/tapTargetCss.test.ts` |
| no untranslated text in a `.tsx` | `frontend/src/i18n/catalogues.test.ts` (the scan: `frontend/src/vendor/agents_kanban/lib/i18nScan.ts`) |

There are no design documents. The why lives in commit bodies, PR descriptions and `CHANGELOG.md`.

## Layout

| path | holds |
|---|---|
| `app/` | Hanami actions (`actions/api/**` = one JSON endpoint each, `actions/spa` = the shell), relations, the shell template |
| `lib/busyyaks/` | the service code: one file per concern (scanner, GitHub collectors, CI checks, launcher client, settings, MCP server, skills, auth) |
| `lib/busyyaks/collector/` | `bin/collector`'s agent-session readers (tmux + `/proc`), one class per agent family |
| `bin/` | entry points: the services (`web`, `mcp`, `scan`, `github`, `notifier`, `writer`), the host programs (`launcher`, `collector`, `yaks`, `daily-report`, `setup`) and admin tools |
| `cli/` | `bin/yaks` (the host CLI) — stdlib only, outside `lib/`, not autoloaded |
| `config/` | `app.rb`, routes, providers (db), the example configs, `rubocop/` (Cookpad's style guide verbatim), `db/migrate/` |
| `frontend/` | the SPA: `src/routes/` (one page each), `components/`, `lib/` (pure derivations + their vitest), `styles/`, `i18n/`, `vendor/agents_kanban` (vendored) |
| `skills/busyyaks/` | the board skills handed to launched sessions |
| `skins/` | the skins as themes (`light.yml`, `dark.yml` = the bases; a file or `<key>/skin.yml` + `backgrounds/` sets colours, style, wallpapers; format in its README) |
| `custom/` | the deployment's own, git-ignored: `skins/`, `styles/*.css` (`docs/CUSTOMIZE.md`); made by `bin/setup check` |
| `vendor/agents_kanban/` | the vendored kanban engine (Ruby) |
| `deploy/` | systemd units + their installers (launcher, collector, daily timer), nginx / frp templates |
| `scripts/ci/` | `test.sh` (every CI stage), the install machines, badges |
| `scripts/lint/`, `scripts/hooks/` | RuboCop in Docker; the pre-commit hook (overcommit in Docker) |
| `test/unit/`, `test/integration/`, `test/support/` | minitest; `support/` = helpers (`Wait`, fake GitHub, parallel runner, coverage) |
| `docs/` | `DEPLOY.md`, `CUSTOMIZE.md`, `AUTH.md`, `DAILY-REPORT.md`, `TESTING.md`, `LINT.md`, `API-kanban.md` |

Processes: six compose services (web · mcp · scanner · github · notifier · writer, one image `busyyaks:local`) and two
host programs (`bin/launcher`: tmux, session starts, a Unix socket the services call; `bin/collector`: agent state off
tmux + `/proc`). Only the writer mounts the projects read-write; only `github` holds the GitHub token, and only `bin/launcher` reads the GitHub Apps' keys (`github_bots`); only the
launcher spawns sessions.

## Commands

The stack and its tests: git + Docker only. The host programs (`bin/launcher`, `bin/collector`, `bin/yaks`): Ruby ≥ 3.2
(stdlib, no gems) + `tmux`.

```bash
bin/setup                                  # .env + config examples, secrets; lists what is left to fill
bin/setup check && docker compose up -d --build --wait web mcp scanner github notifier writer
scripts/ci/test.sh all                     # every CI stage (env: CONTRIBUTING.md § Tests)
scripts/ci/test.sh ruby                    # one stage: lint | ruby | ruby-pg | frontend | flake | audit | secrets | host
scripts/lint/rubocop -a                    # RuboCop autocorrect
docker compose run --rm --build test; s=$?; docker compose --profile test rm -sfv test-postgres; (exit $s)
```

Focused work, inside the test image:

```bash
docker compose run --rm --build test bundle exec rake test TEST=test/unit/scanner_test.rb   # one file, serial
```

- `rake test:parallel` (what CI runs) = one worker per test file, each on its own copy of a migrated database; `rake
  test` = serial.
- The `test` service builds its own image `busyyaks:test`, never `busyyaks:local`: running tests never touches a
  running deployment. Never `docker compose down` to clean up after it — that stops the stack.
- The frontend stage runs `tsc`, ESLint, Prettier and vitest in `frontend/`; `npm run format` there formats.
- Commit hook: `git config core.hooksPath .githooks` + `scripts/hooks/run sign` once per worktree (the hook config is
  signed; re-sign after a change to `.overcommit.yml` or `scripts/hooks/*`, after reading it).

## Definition of done

- The change runs: tests in Docker green (`scripts/ci/test.sh all`), and anything visible checked in a browser on a
  local stack (headless Chrome or puppeteer in Docker), both skins and a phone width when the layout changes.
- Tests come with it: a fix with the test that fails without it, a feature with tests for what it does and what it
  refuses.
- Docs come with it: README, `docs/`, the example config, `.env.example`, and one line under `Unreleased` in
  `CHANGELOG.md`.
- Each commit is one logical change; subject imperative, ≤ ~72 chars, saying what changes for the user; the body says
  why and what was measured.
- If something could not be verified, say so. Never imply it was.

## Conventions

- **No fallbacks.** Missing env or config key → boot refuses, naming it. A failed read (scan, GitHub, launcher, CI) is
  recorded and shown beside the last good one. Never substitute a default, a cached value, another model or a guess.
- **Unknown is not zero.** A value nobody could read is `nil`, shown `—`, never `0`.
- **A deployment is configuration.** No host, IP, domain, port, path or model name in code, compose, tests or examples.
  Env for wiring (`${VAR:?}` in compose, documented in `.env.example`), YAML for what a deployment is.
- **Never exclude a check.** No `skip`, `.only`, `rubocop:disable`, `eslint-disable`, `@ts-ignore`, todo / baseline
  file, per-file `Exclude:`, lowered coverage floor (line 95 % / branch 84 %), `--no-verify`, `|| true`. Fix the code;
  a rule wrong for the project changes in its config for everyone, with the reason.
- **Lint**: RuboCop with Cookpad's guide + performance / rake / sequel / thread_safety, methods ≤ 30 lines, 0 offenses; ESLint
  `recommendedTypeChecked` + react-hooks, `noInlineConfig`, 0 warnings; Prettier `printWidth: 120`. `docs/LINT.md`.
- **Process spawning**: argv arrays only, never a shell string. Services never spawn a host program; they ask the
  launcher over its socket. Host programs (`bin/launcher`, `bin/collector`, `cli/`) use stdlib only.
- **Git**: services read repos only through `bin/git-read` (libgit2 via rugged, one child per read, empty env,
  limits). The git CLI runs only in `bin/launcher` (init / clone) and `yaks update` (its own checkout, hardened env).
- **Settings in the database** are revisions: a save is a new row, `base` = the revision the form loaded (stale → 409),
  every reader asks for the newest at each use — a save applies without a restart.
- **The SPA renders no markdown**: report bodies, notes and card text are rendered server-side (`Busyyaks::Markdown`,
  raw HTML dropped) and injected as HTML.
- **Styles**: page stylesheets in `frontend/src/styles/` use skin tokens only (no colour literal, never
  `prefers-color-scheme`); a new skin is a new `skins/*.yml` file.
- **Words**: every UI string comes from the i18n catalogues; a missing key throws (no English fallback). Server text
  (refusals, report markdown) stays as written.
- **Errors in the API**: `{error}` + a status — 400 bad input, 404, 409 stale, 422 refused (with the reason), 503 a
  dependency down, 504 no answer.

## Vendored code

- `vendor/agents_kanban/` and `frontend/src/vendor/agents_kanban/` are copies of
  [busyyaks_agents_kanban_module](https://github.com/robertziel/busyyaks_agents_kanban_module), pinned by git tree /
  blob ids. A change there is a PR to that repo first; then `KANBAN_ENGINE=<checkout> scripts/vendor-kanban-engine.sh`
  re-vendors it (refuses a copy edited in place).
- Everything busyyaks-specific about the board is a value in `config/kanban.yml` or the host ports in
  `lib/busyyaks/kanban*.rb` — never a fork of engine code.
- `frontend/vendor/` holds patched npm packages with their `VENDOR.md` (why, upstream fix).

## Testing quirks

- **Time**: code reads time only through `Busyyaks::Clock`; tests stub it (`Clock.stub(:monotonic, t) { … }`), wait
  with `test/support/wait.rb` (`Wait.for`), assert an absence after the event that decides it, a duration only from
  below. Never `sleep`, never a timeout of your own.
- **CPU quota**: `ruby`, `ruby-pg`, `frontend` and `flake` run under `--cpus $CI_RUNNER_CPUS` (4,
  `scripts/ci/runner.env`); a host with fewer CPUs, or a daemon that drops the quota, is refused. Do not raise worker
  counts to make a slow test pass.
- **Two databases**: the suite runs on SQLite (`ruby`) and PostgreSQL (`ruby-pg`); a query must hold on both.
- **flake** repeats the test files a change touches 5× (vs `CI_BASE_REF`); a path it cannot map repeats the whole
  suite.
- **A test file never requires another** — shared helpers go in `test/support/`.
- Fake GitHub (`test/support/fake_github.rb`) and a stub `docker` / `gh` replace the network; no test reaches the
  internet.
- `bin/launcher` / `bin/collector` are tested as processes: integration tests run the real programs on the real
  `/proc` with a stub tmux (`test/integration/collector_test.rb`); unit tests use a fake `/proc` + tmux
  (`test/unit/collector_test.rb`).

## Invariants

Fail closed when one cannot be enforced:

- The MCP server is loopback only, never tunnelled; any `Origin` header → 403. Three bearers with fixed scopes; the
  board tools only on the token the launcher hands to a session it started.
- `HostGuard`: only the configured hosts are answered (421 otherwise); a mutation whose Origin is not its Host's → 403.
- A session started from a terminal gets nothing of busyyaks: no MCP server registered user-wide, no skill, no rule in
  a file a CLI loads by itself (`AGENTS.md` — and a `CLAUDE.md` that imports it, where present — holds conventions,
  never board workflow).
- Launcher commands are an allowlist of whole invocations (`launch.commands`, host file, read-only in containers); a
  launcher the settings name that is not on it is refused on save and at launch.
- Folder trust is answered only for configured repos or ones the launcher itself created — never a clone.
- `launch.sandbox: coi` — a session runs in its own coi container; a launcher whose start checks cannot hold there is
  refused at launch, never started on the host instead.
- A GitHub bot (`github_bots`) acts only on a listed repo, only when an owner / member / collaborator asks; its token is
  minted per session for that one repo, goes into a coi box only (as files, the agent gets their paths), and the reviewer
  never approves.
- Secrets: never on a command line, in a log or in an answer. Tokens are write-only in every API (shown as a hint).
- Remote URLs are stored without userinfo.

## Gotchas

- Prose drifts. README and docs can describe what has since changed; check the code before repeating a claim, and fix
  the prose when it is stale.
- Containers run as `${HOST_UID}:${HOST_GID}` with `HOME=/tmp`; `bin/entrypoint` refuses a data dir owned by someone
  else and prints the fix. Root-owned files in a checkout come from a container run as root — remove them with a
  container, not `sudo`.
- The web container mounts repos read-only. Anything that writes a project's files goes through the writer service.
- A migration that runs long can leave web unhealthy past its start period: the other services stay `Created`; run the
  same `docker compose up` again once web is healthy.
- The app services use `network_mode: bridge` (no per-project compose networks); the optional compose `postgres`
  service has no network at all — it is reached through its Unix socket under `data/`.
