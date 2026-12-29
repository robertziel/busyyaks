# Changelog

One line per change a user would notice. Format: [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/);
versions: [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Antigravity CLI (`agy`) harness support: new `agy` launch kind (`--model`, `-i <prompt>`, re-vendored engine), per-launch isolation (`AgyBoard`: overlay `HOME` with merged `.gemini/config/mcp_config.json` so MCP connects before the first turn, `--no-server`, `--add-dir` for staged skills, `--settings` for `queuedMessages: "queue"`, `mcp(busyyaks/*)` allowlist and folder trust, start proof on the running process), `bin/collector` family (`comm: agy`, ignoring utility/daemon subcommands, reading `--model`/`--effort`), screen state rules (idle, working, permission and trust prompts; dialogs and trust prompts answerable from the board) and `config/harnesses.yml` detection.

### Fixed

- Launch works at once after a session died on its own: it is no longer refused with "already registered" or "already runs" until the next notifier pass, and the same type launched again under its name takes over its cards where they are (a lead has them all again; a worker spawned under a dead worker's name gets its own card, the others go back to the lead), with the operator's comments nobody got (a delivered one is not sent again). A start that fails leaves the cards the name held as they were, `kanban_spawn` for a card whose worker died works at once, and a launch that started answers 201 even if the session list cannot be read right after; a card taken from a dead session keeps its unheard comments for the next owner (re-vendored engine).
- A tmux the launcher cannot read (anything but "no server", e.g. Permission denied) is said as `tmux ls failed: …` by the launcher's `sessions`, `agents`, Stop and Clear idle ops instead of answering "no sessions": nothing is ended, released or started on it.
- Updated `simplecov` to 1.4.0 (fixes GHSA-22cm-mw22-5p4v, GHSA-4cj5-hmwx-r888, GHSA-v34c-wjr3-v6v9) and accepted RFC 6750 bearer token characters (`.`, `-`, `+`, `/`, `=`, `~`) in `scripts/ci/lib/forge-api.sh` so GitHub Actions tokens pass `scripts/ci/forge` validation (fixing daily audit alert jobs).

## [0.6.0] - 2026-12-24

### Added

- A compact density (Settings → Appearance → Density: Comfortable / Compact), over any skin: flat hairline panels, lower table rows (Projects: 26 rows on a 1440 × 900 screen instead of 21), a 43px header instead of 53px (a phone's: two rows, 95px instead of 185px), 17px page titles, Today's section heads and the tables' heads in small caps, lower stat tiles on Today (a phone's four: 170px instead of 200px; four in a narrow band stand the label over the figure and the note on two lines, each with the tile's whole width), launch controls as outlines until their row is hovered, and the waiting dock as wide as the agents rail (three kinds waiting: counts and faces, no words). Comfortable is every skin exactly as it was. The Appearance document gains `density` (`bin/appearance-settings import` needs it; `GET /api/settings/appearance` lists `densities`); migration `20261232063000_appearance_density` gives the saved Appearance a successor with `density: comfortable`.
- Today's scan error is a bounded notice: two lines, the whole text behind **Show all** (it was a wall of paths — a whole phone screen, and wider than it).
- Agent usage: CSV / XLSX / JSON export of the table, the activity and the series (`GET /api/usage/export`); custom UTC date ranges with zoom into a day, 3 d and 14 d windows; grouping and filtering by session and by "not attributed"; card titles everywhere; messages and tool calls as chart metrics that also rank the table; activity by size; cache hit rate, active time and the change against the window before; a filter on the grouped dimension drills to the next one; each dropdown lists what the other filters leave.
- A PR's description is short, its other sections are one comment: the description (first line, Why, What, Verified) becomes the squash commit's body (`--message` on `tea pr merge` / `--body-file` on `gh pr merge`), and Summary · impact · Visual · When it happens · Before / after · Code go in ONE `<!-- pr-details -->` comment that is edited in place on every new head.
- Approve once CI is green: at a gate that waits for green CI the Approve button no longer ends in "approval waits for green CI" while CI runs — it reads "Approve once CI passes" and stores the approval, which goes through by itself (approved by who stored it, same code as the button) once CI is green on the same commit. `POST /api/cards/:id/approve` / `move` / `comment` take `when_green`; card JSON `approve_when_green`, `gate_waits_ci`; Cancel withdraws it; a moved head, Force, a drag or archive clears it. Migration `20261231937000_approve_when_green` (engine schema v24).
- A ticket shows what it waits for and what waits for it: two rows under its title on the board ("Waits for" / "Blocks", a chip per card with its column; a click brings that card into view, hovering rings the linked cards), a "Dependencies" section in the card dialog, the waited-for cards by title in the hover peek, and the card JSON's `waits_for` / `blocks` (the parent, and the cards a block's reason names) — also on a board where dependencies are not enforced. Putting a card on hold when others wait for it, or it waits for them, opens a modal listing them (the ones waiting for it ticked): hold only it, or all ticked, in one step; release works the same. A card other cards wait for can now be held (no more "finish or detach them first"); agents still never see a held card, its parent or its children. `POST /api/cards/:id/hold` takes `also`.
- Agent usage (`/usage`, linked from the settings menu and Search): every busyyaks agent session's and subagent's tokens (output, input, cache read, cache write), messages and tool calls, read off Claude Code's transcripts and stored per minute with the project, agent type, card and the column the card was in — filter by type (subagents by role), project, column, model and card, group by type, column, project, card or model, over 24 h / 7 d / 30 d with a stacked chart and the activity list; sessions of CLIs that write no token usage are listed as not reported, never as 0; a figure over minutes some of which could not be read is shown `≥` the sum of the rest, never blanked (`GET /api/usage`, `GET /api/usage/summary`). **New required config key** `usage: { retention_days: 30 }`; reinstall the collector and the launcher (`docs/DEPLOY.md` § Agent usage).

### Changed

- **Breaking:** `config/busyyaks.yml` needs the new key `usage: { retention_days: 30 }` (1..3650, how long the agent usage rows are kept): add it together with the update, before anything restarts — 0.6.0 refuses to boot without it, 0.5.0 with it — then run `deploy/install-collector.sh` and `deploy/install-launcher.sh` ([docs/DEPLOY.md § Agent usage](docs/DEPLOY.md#agent-usage)).
- A session busyyaks did not launch (one the operator runs by hand) files a card through MCP instead of being refused: `kanban_create` with no `tmux_session` and no registered author creates it ownerless, `created_by` = the author, for the board's lead; the "no tmux session … is running" refusal says so.
- "Withdraw approval" in the card dialog asks for a confirm: the button is small and apart from where Approve sits and only opens a modal (focus on "Keep approval"); its confirm sends the withdrawal. One click on it was the only sender of a withdrawal found for three unintended ones.
- PR description pictures are drawn for each change, by the new on-demand `pr-picture` skill (the worker loads it before drawing, the reviewer to check): the picture shows this change's actual problem (real parts, the input that went wrong, what the user saw), its layout picked from the change's shape by a form table, never a copied two-panel example; a swap test (would it fit another PR with only its words changed?) applies to pictures and to sections, and a failure is a major reviewer finding. The SVG look (colours, type, arrows) stays in the skill's `svg-style.md`, now with a parts sheet instead of the example.
- Every PR description follows one standard: a summary for a reader who is not technical (the heading is just "Summary": no slogan in any heading or picture title), impact, an SVG architecture picture and GIFs where they apply, what / why / when / before-after / code / verified. It is the new on-demand `pr-description` skill, named in the core rules, required by the worker's handoff and checked by the reviewer on every head; the PR template, `CONTRIBUTING.md` and the sample workflow carry it. The architecture picture has one SVG look with an example to copy (`svg-style.md`; a mermaid diagram does not replace it), kept on a `card/<id>-media` branch of a private repo or a `docs/<topic>-media` branch of a public one. Public PRs keep their leak rules: no GIF, no video.

### Security

- The image builds libgit2 1.9.8, a security release (writes outside the working directory through crafted trees and patches). busyyaks only reads repos with it, never checks out or applies.
- `rdoc` 8.2.0, a security release (its preview server let other websites read what it serves; a path traversal in the `ri` server on Windows). It comes with the console (`irb`); busyyaks starts neither server.

### Fixed

- The GitHub page opens again when a GitHub App is in the feed: one event by an App (`<name>[bot]`) failed the whole page (`GET /api/github` → 500) in every window. The App is shown like any other actor and links to its page, `github.com/apps/<name>`.
- On a touch screen every control answers a finger on a box 24px tall or more, in both densities: on a phone 488 of 1,512 controls answered on less (now 12 of 1,504) — a project card's launch controls (now 40px; drawn 24px as before), a card's name, the commit log's sha chips, the session badges, the pending chips, the agents panel's links, the Usage feed's copy button (its line cut its 44px box to 20px) … Most are drawn as before and answer on an unpainted box around them that stops at the neighbour's face; a mouse keeps every control's exact box. On a tablet: 642 of 1,621 in landscape and 539 of 1,580 upright, now 13 each. Left under 24px: links inside running text.
- A tap beside a control reaches it: on a touch screen a tap 4px outside a control's box reached the control 73% of the time and nothing 24% of the time; now 85% and 10% (1,536 and 1,439 taps over 23 pages of a 390px phone). The scrollbars' hover colour tested `:hover` on every element, which makes a touch browser take every element for a tap target; the rule is now for screens no finger touches, and `docs/CUSTOMIZE.md` says the same of your own CSS.
- Usage no longer jumps while it loads: the filters and the activity feed are drawn once the figures above them are in (the feed was drawn first and pushed off the screen by the tiles and the chart — a layout shift of 0.33 on a desktop, 0.68 on a phone, now under 0.01), and the line under the title keeps its room before its figures (on a phone it grew from one line to two or three and moved the controls under it 19–38px, on every filter change too).
- A phone's page no longer scrolls sideways: on Projects a row's session badge keeps its own width and wraps to the next line (it pushed the page 27px past a 390px screen); on Today a long waiting chip is cut inside its column (it ran past a 360px screen).
- Today's daily table and the year's figures keep inside their cards: beside the agents rail and on a tablet the table was 12–16px wider than its half of the row (33px in French) and "ALL AUTHORS …" ran 26px out of its card, in a longer language out of the page (80px in Polish at 1024px). On a phone each of the table's columns is as wide as what it says and the bar takes the rest (54px before, now 75–108px at 390px): "niedz. 20.12" was drawn over its bar, and a Japanese head 19px over the next column's.
- A board's tag on Projects ("own columns", "Backlog.md") is no longer drawn in two pieces: on a phone its line broke between the tag's two words or at the space that stood inside the tag (5 of 14 tags on a 390px screen, now none).
- Projects no longer jumps when its launch buttons arrive: they are drawn with the rows (the column grew from 69px to 288px, and on a phone each row grew by a line — a layout shift of up to 0.09).
- A folder's row on Projects has one background: a cell holding 0 or — faded with its figure, which drew darker boxes in the row (seen best over Aurora).
- On a phone the repo mark sits at the page's end instead of the screen's corner, where it covered a figure or the start of a name wherever the page was scrolled to; the waiting widget keeps its place there (it stood 42px higher to clear the mark).
- The header no longer jumps when the logo arrives: every logo tag carries the artwork's size (a phone's header grew from 149px to 185px after the first paint; GitHub's page on a phone: a layout shift of 0.157, now under 0.01).
- The agents panel and a page's first commits are no longer redrawn wider a moment after they show: the monospace face is fetched when the app starts, not when its first text is painted. Where it is a web font (Linux, Android), a page with no sha on it left the panel laid out in the fallback — an attach command 224px wide became 270px once the face arrived and its line wrapped; walking on to Today, every sha chip grew from 59px to 66px.
- A card in a column between two approval steps (Local: Merged) no longer shows the earlier approval as the next step's: the dialog offers "Open public draft" instead of "Approved by … / Withdraw approval", the tile shows no "approved" badge, and Withdraw there is refused instead of moving the card back past a merge.

## [0.5.0] - 2026-12-14

### Added

- Acknowledge a waiting PR: a card waiting in a gate gets an Acknowledge button (card dialog, the Waiting sheet, the Agents row, the Needs-you card) — it keeps its column, owner and approval and leaves Needs you and the waiting counts until something new happens (a move, a handoff, an approval); undo is in the card dialog (Undo acknowledge), and the board shows an "acknowledged" badge on the card; the lists offer the button only where a press takes the card out of Needs you (`acknowledgeable`, not on a card the progress or worker watch escalated); `POST /api/cards/:id/acknowledge`, schema v22, the daily report's `acknowledged` list. Pressing Acknowledge also sends the card's owner session one message (no reminders about this wait, no reply needed), and the core skill tells every agent never to remind the operator about an acknowledged card.
- CI states on a PR: a CI waiting for a runner (or for the jobs it needs) is **queued**, apart from running, passed, failed and could-not-be-read — a Gitea Actions job's "Waiting to run" / "Waiting for needed jobs" text and a GitHub queued check run; a required check Gitea has not posted yet while the commit's other jobs wait is queued, no longer "not reported" (`nochecks`); queued time never counts toward `max_pending_minutes`; a handoff into a green-CI gate is taken on a queued CI (the card is held), the PR tag says "checks queued" (a running CI is the `info` tone, so it no longer looks like queued), the gate's hold text is short ("CI queued since 20:47 UTC · PR #8"), each PR's required-check builds are CI links in the card's links rail (one link per CI run); a pending Gitea Actions status with a text Gitea never writes stays unfinished and says `state text not recognised`, and the watch skips a repo with no `ci_required`, and the watch keeps an open PR's checks read so a card's first handoff is not refused "not read yet". **Behaviour change:** a check queued for over `max_pending_minutes` used to turn stuck; it is now queued until it starts (docs/DEPLOY.md § CI checks).
- One worker per card: agent types take `max_cards` (Settings → Agents, "open cards per session"; the shipped worker and presets: 1). A session at its cap files its next card ownerless for the lead to hand out, and a claim, owner pick, spawn or adoption beyond it is refused — a worker that filed 16 audit cards no longer starts 8 of them itself.
- An SVG attachment previews like a picture: a tile, the lightbox and the card face show it (a file link to one in a comment opens the lightbox too); it is still no screenshot for a UI-change handoff, and opened on its own it runs no script.
- Required CI checks live in each project's workflow: `ci_required: {repo: [check, …]}` in `.busyyaks/workflow.yml` (and the board's Workflow editor) replaces `ci.required` in `config/busyyaks.yml`, which is now refused at boot; a save applies at the next poll without a restart, and a gate with `requires_green_ci` is refused on save without it. `yaks ci required` reads the project's workflow file, from a linked worktree too (upgrading: docs/DEPLOY.md § CI checks). The Workflow editor marks a row it cannot save at its field, and keeps the focus while the board polls.
- Sub-boards: a card is split into a board of its own (`<project>~<card id>`, `kanban_split(id, branch, author, tmux_session)` by the card's owner session, the card dialog's Split into sub-board) whose sub-PRs target the card's branch (only the lead spawns workers for them); the card returns by itself when every sub-card is done or cancelled. Needs the required key `sub_boards` in `config/kanban.yml` (copy it from `config/kanban.example.yml`, or `sub_boards: null` to keep it off; engine Schema v21, migration `20261231830000`) and a `split` column on the project's board. A split card shows Subtickets done/total; `/projects/<project>?tab=board&epic=<slug>` opens a sub-board. Upgrade: copy the `sub_boards` block of `config/kanban.example.yml` into `config/kanban.yml` (boot refuses without the key; docs/DEPLOY.md § Sub-boards); a repo directory named with `~` is refused by the scanner, so an already-enrolled one stops being scanned (a recorded failure) until it is renamed; `bin/rename-project` refuses such a slug and carries a project's sub-boards.
- One CI for Jenkins, GitHub Actions and Gitea Actions: the stage list is `scripts/ci/stages` (read by `test.sh`, the Jenkinsfile and the workflow's matrix), `.github/workflows/ci.yml` runs on Gitea too (repository variables `CI_GATES_RUNNER`, any machine with Docker, and `CI_INSTALL_RUNNER`, a throwaway VM per job with sudo, name the runners, `CI_REGISTRY_MIRROR` the registry mirror or `none`; an unset one fails CI by name; one required job `ci`; a push runs only on the default branch), `scripts/ci/github` is now `scripts/ci/forge` (GitHub or Gitea by the origin's host), and a Gitea Actions status `<workflow> / <job> (<event>)` is read as `<workflow> / <job>`, so a project's `ci_required: {<repo>: [ci / ci]}` holds for a PR head and a merge commit — **upgrade:** a `ci_required` entry for a Gitea repo that names `… (pull_request)` or `… (push)` must drop the suffix, or it never matches (docs/DEPLOY.md § Continuous integration on GitHub and Gitea Actions).
- Gitea hardening: a repo path of dots (`..`) is refused, a host's error text is cut to 200 chars, an answer over 64 MiB or a JSON that is no object is an error in words, "PR #N" links only to GitHub or a connected Gitea, and an https remote matches a connection by its port. A Gitea commit status `warning` reads as a failure and `skipped` as not reported instead of stopping the poll (docs/DEPLOY.md § CI checks).
- A project with two remotes (a Gitea mirror as `origin`, GitHub as `upstream`) links each repo, branch, file, commit and PR on the host it lives on — project page, card Links, report chips, `/commit/<sha>` and the PR preview — and its approval gates read Gitea for the local PR and GitHub for the public one.
- Gitea connects beside GitHub (Settings → Git hosts: server URL + a read token): a card's local PR is read from Gitea (`/pulls/<n>`), its public PR from GitHub — states, the CI gate (commit statuses such as `jenkins/ci`) and the PR preview with its diff. Each host polls on its own pause, each project's `ci_required` takes `<host>/<owner>/<name>` keys, and the board accepts PR links on any host (docs/DEPLOY.md § Git hosts). A Gitea Actions status's relative `target_url` (`/o/r/actions/runs/N/jobs/M`) is read as a URL on that Gitea, so a handoff can match the head's build; a value that is no path and no http(s) URL is none.
- MCP calls are logged per request (tool, scope, outcome, duration; never arguments) listed at /api/mcp_calls and shown on Settings → MCP activity (figures per window and per tool, then the calls); `mcp_calls: { retention_days: 30 }` is a new required key in `config/busyyaks.yml`.
- busyyaks on GitHub as two Apps of your own (`github_bots`, required key; add `github_bots: null` to keep it off): label an issue or mention the coder bot, and a card lands in that repo's board Backlog and the bot replies; request a review from the reviewer bot, and a sandboxed session reviews the PR as the bot. It comments or requests changes, never approves. Each session gets a 1-hour token for that one repo (docs/DEPLOY.md § GitHub bots).
- `launch.sandbox` (required key in `config/busyyaks.yml`; add `sandbox: null` to keep sessions on the host): `kind: coi` runs each Claude Code session in its own coi system container — none of your keys, tokens or environment inside, its own Docker, egress and monitoring per the coi profile (`deploy/coi/profile.example.toml`); the board's MCP is mapped in, the container removed when the session ends.
- The sandbox can be turned on from the web: a Sandbox step on `/hello` and the same panel on Settings → Agents & launchers check the host (coi, Incus, the `incus-admin` group, the Incus project, the base image, the profile, `coi health`), each failure with the command that fixes it; Install profile copies the example profile; the launchers coi would refuse are listed with the agent types that use them; Enable rewrites `launch.sandbox` and restarts the launcher. Turning it off stays a host file edit. The README has an "Isolation and security" section.
- A new install runs agent sessions in coi by default: `install.sh` runs the new `yaks sandbox setup` (the pinned coi release, its installer and binary checked by sha256, the `incus-admin` group, the Incus project, the profile, the base image, `coi health`; it may ask for sudo) and stops when the host cannot run it. `install.sh --no-sandbox` / `bin/setup --no-sandbox` keep sessions on the host. Boxed sessions push and open PRs only through `github_bots` or a credential in the coi profile. An existing config is not changed.
- A boxed session's agent shows under its repo in the agents sidebar, and the launcher's start check no longer takes the `incus exec` that carries claude's argv for claude itself. `scripts/ci/sandbox-e2e` checks a real coi box end to end with a fake agent: the board's tools, typed comments, git in a worktree, nothing of the host's environment inside.
- On a phone the waiting widget gives way to one round agent face, the agent that most needs you (blocked, then a PR to review, then at work), and a tap opens the agents list. Wider screens keep the waiting widget as it was.
- Customize has a Skin carousel: every skin drawn small from its colours, corners and wallpaper; a click shows it at once, Done saves it for every browser (beside the layout), Cancel puts the previous one back. Swipe it on a phone, ‹ › or the arrow keys on a computer. Switching Customize on or off glides: the navbar's links grow into chips and back and the bar slides in (none under reduced motion).
- The README opens with an animated hero drawn like the board: live agent sessions with their faces, and cards — each with its agent's face, label bars and a pill — moving to Merged, pausing in Human Check for the operator (wide eyes, a hop, "needs you") and closing their eyes once merged; a light and a dark version, and a stacked one that stays legible on a phone; it holds still for readers who ask for reduced motion.
- Settings → Install: every `.env` value on one page, checked (each value and the cross-checks), applied (the stack
  recreated, rolled back if compose fails) by the launcher; secrets shown only as "set · N chars" and rotated, never
  typed; host paths stay fixed. `yaks update` refuses on an install.sh install (`install.sh --version` updates it) and
  checks the new version's config before building.
- `install.sh`: busyyaks in one command on Linux (x86_64, arm64) — the release's source, its packaged host programs and
  tmux (checked against `SHA256SUMS`), `bin/setup`, compose, the systemd user units and a `yaks` command; run it
  again to update. Needs Docker, git, curl, systemd and `claude`; no Ruby, tmux or Node.
- `scripts/build-binary` packs the host programs (launcher, collector, `yaks`) into one executable with its own Ruby
  (tebako) plus a static tmux; CI stage `binary` runs every launcher and collector integration test against it.
- `deploy/install-launcher.sh` / `install-collector.sh` run the packaged binary when `BUSYYAKS_BIN` is set: no Ruby
  on the host. `bin/launcher --check` runs every start check and exits without binding the socket.

### Fixed

- `scripts/vendor-kanban-engine.sh` runs the engine's react suite in the shape of the engine's own CI stage (the CPU quota and worker count its `scripts/ci/runner.env` names; refused without it) instead of one worker per CPU of the host, where tests hit their 5 s timeout.
- A CI gate no longer reads a skipped check as green: on Gitea and GitHub a push to a PR's branch can post the required check as `skipped` before the PR's own run has reported it, and the gate showed "CI success" until then. A skipped job now counts for nothing: alone, the required check is "not reported" and the gate waits; a real result on the commit stands, also when a skipped one is posted later. **Upgrade:** a required check that your CI skips on purpose for some changes no longer passes the gate.
- Two flaky tests fixed: the desktop chooser's spawn-error test no longer races another process for a released port, and the collector's hung-tmux test no longer fails when a host stall delays an ordinary tmux call — `bin/collector`'s tmux deadline is now decided by `Busyyaks::Clock` alone (a hung call is noticed up to 0.1 s after its deadline), so the test drives the clock
- A repo listed in `launch.trusted_paths` that was moved or deleted no longer keeps the launcher from starting (every launch failed with "launcher not reachable"): it is not trusted and is named in the launcher's log and in a launch's refusal; the other repos launch as before.
- A gateway launcher whose gateway swaps its model no longer strands every launch on a pinned id: a subagent role may now run the session's own model on a `claude_code` launcher (Settings → Agents & launchers → Subagent models: *session's model*, `@session` in `bin/model-settings`), dispatched with no model argument; an unset role is still refused. A skill names such a role as `{{model_arg:<role>}}`; a project skill that still writes the bare `{{model:<role>}}` for it refuses the launch, naming the role. Together with an agent type's *harness default*, a session and its subagents follow whatever the gateway serves. Your own skills: write `{{model_arg:<role>}}` (the whole `model: "<id>"` clause); a bare `{{model:<role>}}` of a role on the session's model is refused at launch, naming it.
- `bin/setup` runs on macOS: it read owners and modes with GNU `stat -c`, which a Mac refuses (`stat: illegal
  option -- c`); it now uses `stat -f` there.
- `minimatch` 11.0.10 (was 11.0.9, a lint tool's dependency, not in the app's bundle): fixes GHSA-3924-r96c-gp9w.

### Changed

- Sessions on a host use one Gitea login (`tea`) as they use `gh` for GitHub, and the board skill tells them so instead of asking for a token; setup in docs/DEPLOY.md § Git hosts.
- The README lists the sandbox options (`none` = `launch.sandbox: null`, `coi` = `{kind, coi, incus, incus_project, profile}`) and what boot refuses.
- A worker session plans and a subagent writes the code: the worker writes the plan, then hands it to one `implement` subagent per card (new on-demand skill `implement`), which writes the code, tests and docs, runs the checks in Docker and commits; every later fix goes to the same subagent. Upgrading adds the `implement` role with no model: set it on Settings → Agents & launchers → Subagent models before the next launch (docs/DEPLOY.md).
- An agent type left unset on a launcher whose harness picks its own (`claude_code`, `hermes`, `codex`, `pi` — the engine passes no model flag and the harness starts its live default) launches the harness's own pick instead of being refused. A subagent role still runs an id pinned on Settings → Agents & launchers (each skill writes that role's id), and an opencode type still needs a model (its host hands the model to the per-run config). Clear the type's model chip on the page to run the harness's own default, or pin an id to force one.
- `bin/setup` writes the host paths itself — `LAUNCHER_RUN_DIR` (`~/.local/state/busyyaks/run`) and
  `GIT_EXCLUDES_FILE` (git's own global ignore file, created empty when missing) — where `.env` leaves them empty;
  `bin/setup --projects-root DIR` fills `PROJECTS_ROOT` too, so a first run leaves nothing to type.
- The Terminal link and the iTerm command every agent session row shows are set on the Hello screen and on Settings →
  Terminal, no longer in `.env` (`TEAM_TERMINAL_URL`, `SSH_ATTACH_TEMPLATE` are gone; move yours with
  `docker compose exec -T web bin/terminal-settings import-env < .env`, then delete the two lines). Until they are
  set a session row shows neither link. The iTerm command is one command: `; | & $ ( ) < >` and the like outside
  `{session}` are refused, as are control and text-direction characters.
- `config/busyyaks.yml` needs `launch.tmux`: `tmux` (the one on PATH, as before) or the absolute path of a tmux of
  your own; the launcher and the collector run that one. A config without it stops them, naming the key.
- `bin/busyyaks launcher | collector | yaks` runs each host program; packaged as one binary it reads the install from
  `BUSYYAKS_HOME`.
- A card's picture or video opened large now steps to the card's next or previous one: ‹ / › beside it, ← / →, or a swipe on a phone; the caption shows which one of how many.
- Customize now works on every page and rearranges the navbar too: drag or move Today, Projects, Reports, GitHub and Session boards, hide one (+ adds it back), and add up to 12 links of your own to pages of the dashboard (a name and a path such as `/projects/<repo>?tab=board`; never another site). The navbar is saved with the page layout as one revision, for every browser.
- A card shows one tag per subagent its owner session runs, under the owner's tag and drawn like it: what the subagent
  was sent to do and for how long, beside its face coloured by its role (hover: its name and tokens).
- Agents hand a card to a review gate that waits for green CI as soon as review ends, while its PR's CI still runs: the card waits there marked "waiting for CI", the Approve still waits for green, and the board says "ready for your approval" on green or pings the owner on red. Unread, red or stuck CI is refused as before, and a gate after the merge still waits for the merge commit's green CI; a fix made in the gate is handed off again in place.
- Scrollbars are thin and drawn in the skin's own colours over a clear track on every page (no grey or black gutter on a light, dark or wallpaper skin), stronger while the pointer or the keyboard focus is inside a scroller; a page that grows past the window no longer shifts sideways.
- Runs on Hanami 3 (hanami 3.0.3, hanami-action replaces hanami-controller, router 3.0.1, view 3.0.3, db 3.0.0): same API and pages; a request body is now parsed by the action, so the app names its accepted formats (HTML forms, JSON, any other type as before).
- Every dependency at its latest stable release. Ruby 4.0 (the images; the host programs still run on Ruby 3.2+), React 19, Vite 8, Vitest 5, ESLint 10 with react-hooks 7 (its new rules fixed in the components, none disabled), TypeScript 6.0 (7.0 ships no compiler API, which the untranslated-text scan needs, and typescript-eslint does not support it yet), minitest 6, simplecov 1.3, commonmarker 3 (code blocks render as before), Puma 8.1.4, Sequel 5.111, dry-rb, RuboCop 1.93 and the rest of the lockfiles; Node 26 LTS, ShellCheck 0.12 (its new checks fixed in the scripts), the docker CLI 29.10 in CI. The kanban engine is re-vendored with the same updates.
- **PostgreSQL 19** for the compose `postgres` service (was 16). Its cluster moves to `data/postgres/19/docker`; a deployment on the compose service upgrades once by dump and restore (docs/DEPLOY.md § Upgrading PostgreSQL). Until then the service refuses to start on the old cluster and says so, instead of starting an empty database.
- The waiting widget drops its "external" segment and tab: cards held by CI or blocked on something outside the board are nothing for you to act on, and the board header drops its "N blocked externally" pill too. Each blocked card keeps its badge on the board and its flag in the agents sidebar.

## [0.4.0] - 2026-12-03

### Added

- Customize mode: a **Customize** switch in the header (Alt+Shift+C) turns Today's sections into tiles — drag one by its name (a mouse at once; a finger after a press-and-hold, so a swipe still scrolls) or use its ↑ / ↓ buttons to move it, − to hide it (it waits in the bar to be added back), half or full width (two halves side by side keep Today's proportions), Reset for the default; a save that fails as you leave the page keeps your changes for your return. Done or the switch save it as one revision (Esc or Cancel drop the changes) for every browser and device (`bin/layout-settings show | import`); motion is off under "reduce motion". Your own CSS: `./custom/styles/*.css` is loaded after busyyaks's on every page, live. `./custom` is made by `bin/setup check` / `yaks update`. How: `docs/CUSTOMIZE.md`.
- Keys for everything: one registry of the app's shortcuts — search (⌘K / Ctrl+K), the cheatsheet (⌘/ / Ctrl+/), go to Today / Projects / Reports / GitHub / Appearance (Alt+Shift+1…4, 0), next skin (Alt+Shift+T), next wallpaper (Alt+Shift+W) — each re-recordable, turned off or reset per browser on Settings → Shortcuts (a key the browser owns or another action has is refused; stored keys that are not readable bind nothing and are said so). The cheatsheet lists them all, the dictation key and the board's keys; ⌘K is also a command palette (every action, a switch to each skin, every settings page; `>` for commands only).
- Skins grow into themes: a skin may set its font, corner radius, text size and frosted glass beside its colours, and a folder skin (`skins/<key>/skin.yml` + `backgrounds/`) brings its wallpapers (new: Aurora). Your own skins go in `./custom/skins/` (git-ignored, mounted read-only; a checkout that kept them in `./data/skins/` moves them: `docs/DEPLOY.md` § Skins and Appearance) and apply without a restart; a broken file is reported beside the last good skins. The chosen skin, font, text size and wallpaper are now saved for the whole deployment (every browser and device follows; the per-browser choice is gone) on the new Settings → Appearance page, with previews (a skin file added since the page loaded is in its grid at once). A saved skin, wallpaper, font or size whose file is gone is named on every page and kept until you choose again or **Forget** it — it never blocks another save. How to make your own: `docs/CUSTOMIZE.md`; the format: `skins/README.md`.
- Bring your own harness: busyyaks ships no agent CLI of its own. Besides Claude Code and Hermes, a launcher may now be Codex (`codex`), OpenCode (`opencode`) or Pi (`pi`): each session gets its skills and the board's MCP for itself only (never in your own CLI config; the token on no command line), the start is checked, its state is read off its screen and card comments are typed into it (Codex: only while idle, since it drops a running answer on a line typed mid-turn). The hello screen finds OpenCode and Pi too. README § Harnesses: bring your own.

- README GIFs: a board in use, Today → Projects → board, the Linux install and the first start; `scripts/readme-images/gifs` films them on the demo stage and on a disposable machine.
- A card's PR opens in the page: a click on its Links row shows the description and the diff fullscreen. Comment on any line (and on the whole PR), typed or dictated; the comments stay drafts in your browser until **Send**, which posts them as one card comment, so the card's agent gets one ping for the whole review.
- In the PR preview a code line of 140 characters is shown whole on a laptop or a tablet (the font steps between 12 and 10 px, never smaller, the file list folds above the diff); a longer line, or a phone, scrolls sideways. On a phone the description starts folded and the comment box takes one row until it is used.
- PR rows in a card's Links show the PR's state, title and repo, and the git host's logo as a compact button that opens the PR there.
- `AGENTS.md`: the repo's conventions for any coding agent (contracts, layout, commands, definition of done, testing quirks, invariants).
- Settings → Agents & launchers shows the agent types as tiles: face, name, a one-line description, and how many launchers, on-demand skills and column types each has. A tile opens the type's editor in a side drawer; **+ Create agent** asks for a key, a name and a description, or starts from a preset. An agent type may now carry that description (one line, up to 200 characters; no session reads it).
- Models per harness: each launcher lists the model ids it runs; every agent type and subagent role (qa, reviewer, critic, security, design, audit, supervisor) has a model per launcher on Settings → Agents & launchers, and a project's Settings tab → Models can override any of them. Launches and the skills a session gets use the effective model; a pair with no model is refused, naming it. `bin/model-settings show | import [--project <slug>]`.
- Each agent comment on a card shows a chip with the model and tokens its run spent (input, output, cache, duration and tool calls in the same chip, grown by a click or tap into one box over the comment and folded by the chip, its ×, Escape, a click elsewhere or a resize; `—` for what was not read, never 0), and one more chip above the activity sums the runs of the card's agent comments per model (comments, input, output, cache read, total; work that wrote no comment is not in it). `bin/collector` reads them off Claude Code's own transcripts (new required key `agents.collector.transcripts`); an operator's comment never has one.
- Board column modes: a three-icon switch in the board header — all open · open on click (Backlog, Done and Cancelled start as narrow strips) · one at a time. A folded column shows its cards as small tiles (number, agent face, status); clicking a tile opens the column and brings that card into view. Opening and folding animate (none with reduced motion). Your choice is kept in this browser.

### Changed

- Aurora is the default look: a new deployment shows it, and one whose Appearance nobody ever saved switches to it on the update (a saved choice is kept). The installed app's window colour follows (Aurora's `--bg`). The README and docs screenshots, the board and Today GIFs and the five harness GIFs show it; the harness film refuses a page in another skin.
- Settings → Daily report has no context window field: each run reads the lead model's `max_model_len` from the gateway (GET /models), so it follows the model actually served; the child model must report a window at least as large. A gateway that reports none is offline for the report, named in the log. Saved settings lose the key as a new revision.

- Every dropdown in Settings, a project's Settings tab, Daily report and Dictation is the app's own menu (as on the board), never the browser's system list: one look in both skins, disabled and grouped options, keyboard. Text fields share one style and focus ring; Add buttons are sized to their words; a dropdown low on a page no longer closes the moment it opens.

- The Agents rail: an opened session shows only what to act on and where to go — its dialogs, questions and reviews, a link to each of its cards (column and what it waits for), a screen error, and its tmux / Claude / iTerm / terminal links. The pane title, engine and model, state source, the subagents / workflows / tasks list and Open terminal (still on the board's session strip) are gone.
- PR rows and the PR preview read at a glance: a row is two lines (the title, then the face of who assigned the PR in its agent type's colour, number, repo and state); the preview opens on the code (the description folded, the title focused), GitHub and Close are icons, the file's name stays at the top while its lines scroll, a line comment is a speech bubble (quiet on touch, rows a line high), and Send says whom it pings, with their face.
- Card markdown renders in time linear in its length (kanban engine): an unclosed ``` with a long line, which a PR's description may hold, kept a web thread busy for 20 s.
- Modal backdrops (the agent drawer, Clear idle, search) follow the skin: a new `--scrim` token, set by both base skins.
- Lint: RuboCop fails on a method over 30 lines, tests included (`Metrics/MethodLength`); the long methods and the two largest test files are split, with no change in behaviour.
- `minimatch` 11.0.9 (was 11.0.5, a lint tool's dependency, not in the app's bundle): fixes GHSA-cf2h-pxjq-68xw, GHSA-c859-jr93-m5j4 and GHSA-hqmv-qgp3-jx75.
- `rack` 3.2.9 (was 3.2.8): fixes GHSA-58mf-c3jj-277p, CPU exhaustion in the multipart parser.

## [0.3.1] - 2026-11-28

### Added

- The dashboard and its board in seven languages: English, Polish, Japanese, German, Spanish, French and Korean. It starts in your browser's language (English when it is none of these) and can be changed in the settings menu or on the setup wizard's Skin step (Auto goes back to the browser's); dates, durations and numbers follow it. Text the server writes — card titles, comments, column names, refusals — is shown as written.

### Changed

- Faster on a slow connection: the web app sends its scripts, styles and every JSON answer gzipped (the board's data about 14× smaller, the app's code about 3×), the terminal's code loads only when a terminal opens, and the page shows the loading yak instead of a blank screen while the app downloads. Measured on a throttled "Slow 3G" link: a page is ready in 11 s instead of 32 s, first paint at 6 s instead of 15 s.

### Fixed

- A card that went round again after its approve (merged, deployed, moved back for more work) can be handed off once more: the first gate no longer calls its earlier PRs "merged before its approval" when your approve came before their merge. A PR merged ahead of its approval is still refused.
- `deploy/install-collector.sh` waits for the collector's first snapshot as long as the same collector process runs (up to 300 s), instead of failing after 10 s: the first pass reads the last 48 h of agent transcripts for the comment chips, and the install reported a running collector as failed.
- The waiting widget's live poll no longer cancels itself on a slow connection (a poll still out is never restarted by the next one).
- A slow connection no longer shows the page as reconnecting / "busyyaks is not answering": a health check may take up to 10 s (was 2.5 s, which a Slow 3G link already needed most of); a server that is gone is still reported at once.

## [0.3.0] - 2026-11-28

### Added

- Board: the "+ Add a card" box has the dictation mic beside Add — once the recording stops, the card is created at once (its description = everything you said) and opens.
- Card dialog: the title and the description dictate too — the title's own mic saves it once the recording stops, the description editor has the comment box's mic; Esc while dictating stops the dictation instead of closing the editor or the card.
- Agent types per board: **Settings → Agents & launchers → Add preset** adds a ready type (Copywriter, Researcher), and any type can be marked **opt-in per board** — a board runs it only when its repo's `.busyyaks/agents.yml` lists it under `use`. The same file (edited on the project's **Settings** tab, **Agent types**) gives the board its own roles (a type plus a brief) and says which type or role the lead starts for a card in each column; any other start is refused naming the right one. On-demand **security** and **design** critic skills ship beside the critic. Each agent type gets a **colour** (a palette of skin colours, picked on its row): every face of the type wears it on every board. Settings lists the types as folded rows (face, name, what it is); the project's Agent types is a form — a chip per opt-in type, a row per role with its brief, a pick per column — with the YAML one click away.
- Error pages have the yak: a 404 page (the yak looking for the page), a page that fails to load (lost for a 404, unplugged when the request never reached the server, its load fallen off for any other error), a page that crashes while rendering (the error and Reload instead of a blank screen), and the connection-down banner — now **No internet** when the device is offline and **busyyaks is not answering** otherwise, as wide as a phone allows. A failed refresh over a page still showing its data stays a slim bar.

### Changed

- Card PR tags: a PR whose CI is still running says **checks running**, no longer "checks failing". The CI tag comes from the same read the approval gate uses (required checks only): checks passed · running · failed · stuck · not reported · not read yet · unknown (with why), plus "informational check failed" beside a green; GitHub's "has hooks" no longer shows as "hooks pending". The hover names the head and when it was read.
- Agent skills: every visible change a session makes is proven by one image per change — before | after side by side, the changed area boxed, the change's number as a badge — posted on the card when that change lands, not saved up for the handoff; QA fails a change without one.
- README: says what the board enforces and what only the agent skills ask — gate columns and their green-CI check are the board's workflow (green CI off by default, the operator's drag never refused by it); never merging before the approval is a skill rule; only a protected branch on the git host can stop a merge.

## [0.2.0] - 2026-11-26

### Added

- Board card faces: a small tag beside the assignee's face says what its agent is doing now — thinking / the tool it runs and for how long, `needs you` when it is stopped on a dialog, and while it is idle what the card waits for (`waiting for your answer`, `waiting for CI`, `blocked externally`, `waiting for you`), else `idle`; `not running` when its session is gone.
- Card dialog: the comment box stays at the bottom of the card while it scrolls, so writing a comment needs no scrolling; a long draft scrolls inside the box, and a "Write a comment" button (keyboard focus, top of the card) jumps to it.
- Comment actions: a card's comment box offers **Comment** (pings the owner, no move) and one **Comment & <transition> → <column>** button per workflow transition marked `comment: true` out of the card's column — the comment is posted and the card moved in one step. Marked per transition in the board (`.busyyaks/workflow.yml` or the Workflow editor's "Comment action" checkbox), never in code.
- Tab alert: a card that starts waiting for you (a question or a gate) while busyyaks is not in front of you puts `(N new)` in the tab title and a dot on the favicon, and sets the page's theme colour; looking at the tab clears them, even while the card still waits.
- Priority orders the work on our side: a card's priority (high → medium → low → none, then the oldest) decides which card a lead adopts and hands a worker first, which ping a session is typed first, and the merge order — the **approved queue** of the cards approved into one column (e.g. Awaiting merge), shown on the card face as "⇅ queue n/m" and named in the approve ping. Order only: nothing is refused for it.
- **Settings → Dictation**: the card dialog's mic is set on a page — on / off, the speech server's model picked from the models the server lists (a model it does not serve is refused on Save), the timeout and the longest recording, a **Test** button, and the revisions kept; a save applies to the next recording without a restart. The speech server's URL and token are set there too (**Connect** reads its models; the token is never shown back, and a new URL needs its token typed again).

### Changed

- Only you move a card out of Backlog: no agent takes a card out of a parked column (Backlog) or works one there, whatever the workflow says. A workflow giving agents a way out of a parked column is refused naming the transition; the upgrade's migration makes every stored board's way out (Prioritise) yours, and the writer writes each board back to its `.busyyaks/workflow.yml`. A board whose own column is typed parked for agent work (e.g. a `Waiting` column) needs that column retyped to `queued`.
- Pull request template: What · Why · Verified (with a required `Not verified:` line) · an optional Visual, above the contributor checklist.
- **Breaking:** GitHub is optional, connected on **Settings → Git hosts** instead of `.env` (GitLab coming soon); upgrading imports the old keys once ([docs/DEPLOY.md § Git hosts](docs/DEPLOY.md#git-hosts-github)).
- Dictation's settings moved from `config/busyyaks.yml` to the database: a `dictation` key there stops the web boot with the steps to move it (`bin/dictation-settings import`); `.env` `DICTATION_URL` / `DICTATION_TOKEN` are gone — `bin/setup check` refuses them, set the server on the page.

### Fixed

- Card handoff: the screenshots of a UI change show once, in the card's Attachments — the handoff panel no longer repeats every picture attached to the card; its "UI change · N screenshots in Attachments ↓" brings that list into view; a handoff whose QA text embeds or links one of the card's attachments is refused, naming it.
- Approve: a card whose pull request GitHub is still checking for conflicts (`mergeable: computing`, for a minute or two after any merge into its base) is approved instead of refused with 422; a conflict GitHub finds after the Approve holds the card's next step until it is rebased.
- Scanner: a repo gone from the projects directory no longer counts in the daily stats and reports — its commit and daily rows are removed (read again if it comes back); a directory the scan cannot list keeps the rows of the repos under it and is named in the scan's error.
- Project page: the session list follows started and ended sessions without a reload, and while the launcher is down it keeps the last list, dimmed, with the launcher's error.
- Folder-trust prompt: a session started in a repo busyyaks does not trust shows Claude Code's trust prompt on the page as a question with its two choices ("No, exit" / "Yes, I trust this folder"); your click moves the cursor onto the choice, checked on the screen, and presses Enter. The prompt draws its choices without numbers, so before this the session showed as blocked with nothing to press.
- Live pages (the board, the waiting widget, Today): a refresh that fails after a change is retried on the next poll and shown as "live · error" until it lands — a card moved on the server no longer stays in its old column under a green live mark.
- Projects: a repo whose HEAD is detached shows `detached @ <sha7>` (the full sha on hover, found by search) instead of an empty branch; the upgrade's migration clears every stored empty branch, and the next scan fills in the sha.
- Card tables: a link chip (commit, branch, PR) in a table cell stays one pill on one line — a commit shows its sha (the subject on hover), a long label is cut with an ellipsis, and a table wider than the card scrolls inside itself; a table written with an empty header row (`| | |`) draws no empty band above its rows.
- An agent whose turn ended while work it started in the background still runs (a watch on its tests, a shell) no longer shows as `idle`: it shows as working, with how long it has waited — `⏳ 1 monitor · 6m` on the card face, `waiting on 1 monitor · 6m 37s` in the card's live line, `waiting · 1 monitor · 6m` on the project page and in the Agents sidebar, read from the count Claude Code shows under its prompt. Clear idle no longer stops such a session after 30 quiet minutes.
- Dictation with a speech server whose word timings carry no leading space (OpenAI, NVIDIA Parakeet on vLLM / NeMo): the words were run together ("Movethecard"); each word's space is now read from the answer's text, and an answer whose words are not in its text is refused with the reason.

## [0.1.0] - 2026-11-25

### Added

- Session isolation: busyyaks touches only the sessions it starts. Every session it starts is named `by_…` and proven by a launch record (its pane's pid + start time); a tmux session started by hand — any project, any harness — is never listed, typed into, answered, attached to, read or stopped, and the collector never reads its panes. Stop says "not started by busyyaks" for one.
- The board MCP reaches only a launched session: the new bearer `MCP_BOARD_TOKEN` (written by `bin/setup`) carries every `kanban_*` tool and is handed to each launched session in its own stage (Claude Code `--mcp-config`, Hermes its overlay); `MCP_TOKEN` has no board tool and no board text. Nothing busyyaks is registered user-wide.
- Agent rules in the web: **Settings → Agent rules** shows and edits every markdown busyyaks's sessions get — the core skill, each agent type's file (Team lead, Worker, Sub team), the on-demand skills (reviewer, qa, critic) and this deployment's layer — one card per file, in launch order per type, with each type's launch budget. A project's page → **Settings** edits every file of its `.busyyaks/skills/`; a project file adds to the global rules of its type or, with `mode: replace`, replaces them, and a project skill named like a global one replaces it for that project. Saves go through the writer; nothing needs installing — every launch reads the files.
- On-demand skills `qa` and `critic` (QA before a handoff; an independent critic before the operator's gate), editable like the reviewer.
- A running lead starts at once: at launch it assigns every card that is the agents' responsibility its own worker and follows up.
- When a busyyaks session ends, its systemd scope is stopped: what it left running in the background ends with it.
- `bin/setup secrets`: writes a secret a newer version adds to an existing `.env`; `yaks update` runs it before its backup.
- `CITATION.cff`: how to cite busyyaks (GitHub's "Cite this repository"); its version and date follow the newest release in this file.
- A board card whose agent is working (thinking, running a tool, writing, waiting on its subagents) glows blue, read from the same screen evidence as the live agent line; no glow when idle, without evidence or when the agents read failed (the board says why); a card that needs you stays red. `GET /api/projects/*slug/board/live` answers the whole board from one shared agents snapshot. Colour: skin token `--working` (`--ak-working` in `config/kanban.yml` theme).
- CI checks for the approval gate: only each repo's required contexts gate (`ci.required`, the rest informational); a check pending past `ci.max_pending_minutes` turns red as stuck and pings the owner once; every page of checks is read; one bad PR no longer stops the others; a handoff's build URL must be the head's; `/github` names enrolled repos missing from `ci.required`.
- Agent faces: every agent wears two eyes on a disc in its type's colour (`config/kanban.yml` theme `--ak-face-type-<type>`; `face_roles` colours subagent roles such as `reviewer-*`, `qa-*`), its mood from the live session — in comments, card faces, the project's tmux list and the Agents sidebar. A person shows their picture from `avatar_url` (an https template with the email's SHA-256, e.g. Gravatar with `d=404`; its origin joins the CSP `img-src`), else the initials.
- Who is at work on a card now: `GET /api/cards/:id/live` adds `present`; `GET /api/projects/*slug/board/presence` returns it for every card, and the board shows those faces on the card faces. `/api/agents` adds `agent`, `agent_type` and `phase` to each session.
- Every PR assigned to a card is watched: one closed without merging alarms the card and pings its owner once, with the reason (base deleted · head deleted · closed by a person); its PR tag says it (`closed: base deleted`) and the approval gate refuses with it.
- A card's PRs show their base, draft, mergeability and auto-merge: a tag `base: <ref>` when a PR is not on its side's branch, `draft`, `conflicts` · `behind` · `mergeable: computing`, `auto-merge`, with the details on hover. The approval gate refuses a PR on the wrong base, a draft, one with conflicts, one GitHub is still computing, one whose mergeable state busyyaks does not know, and one with auto-merge on; `behind` is only a warning.
- An agent session's live terminal in the dashboard: **Open terminal** in the Agents sidebar and a **Terminals** section on a card (one tab per agent session working on it). Read-only until **Take control**; every open, take and release is logged on the session's cards. See `docs/DEPLOY.md` § Terminals.
- An agent-session collector, `bin/collector` (Claude Code and Hermes panes in this user's tmux): installed with `deploy/install-collector.sh`, checked by `yaks doctor`; the Agents sidebar, dialog detection and typed card comments work without a separate program. The shipped example config uses it.
- Live agent status on a card: above the newest comment, what its agent is doing now (thinking, writing, running a tool and which, waiting for its subagents, idle), with the turn's time and tokens, read from the agent's screen; `working` when nothing on screen says more.
- Board: a card face shows its newest picture attachment.
- Attachments: mp4 and webm videos play in the card dialog and can be scrubbed; add `video/webm` to `.env` `ATTACHMENT_TYPES` to accept webm.
- Card dialog: a **Force** button beside every Approve approves without the CI check.
- Progress watch: a working or review card with no progress (no agent comment or move, no new PR head, CI result or branch tip) for `progress_watch.stale_minutes` pings its owner with the last evidence, then comments on the card, then counts as waiting for you.
- Workflow per project in `<repo>/.busyyaks/workflow.yml` (git-ignored): the board's columns and transitions are read from and written to that file by the new `writer` service; a file the board refuses is named in the board header. See `docs/DEPLOY.md` § The writer service and `.busyyaks/workflow.yml`.
- GitHub webhooks wake the PR and CI polls: `POST /api/github/hook` (HMAC-checked) makes the github service read the PRs a delivery names within seconds. See `docs/DEPLOY.md` § GitHub webhook.
- Settings → Runtime: the services' timing (scan, writer sync, GitHub and CI polls, notifier, watchdog grace) edited in the dashboard, applied without a restart. See `docs/DEPLOY.md` § Runtime settings.
- Settings → Updates and `yaks update [--main] [--check]`: check this checkout for a newer release tag or branch head and apply it (fast-forward, image build, database backup, services restarted); the settings cog shows a dot when one is available. See `docs/DEPLOY.md` § Updates.
- Setup wizard: a Skin step; the agent CLIs found on the host (Claude Code, Hermes, Codex) with their install link or the allowlist line to add; reopened from the settings cog it edits the current values.
- Skills: each session busyyaks launches gets the board workflow as skills for that launch only (busyyaks's, this deployment's and the repo's own `.busyyaks/skills/`), never installed user-wide. See README § Skills.
- Remote servers over ssh: `yaks remote add / connect / attach` reaches a busyyaks server on another machine; the desktop app opens a server chooser (`yaks desktop open`); the dashboard shows the connection's state and dims when it is down. See README § Remote.
- `yaks ci required OWNER/NAME` prints a repo's required CI checks from `ci.required`.
- Agents sidebar: a **Hide finished** toggle.
- A GitHub link label fixed at the bottom left of every page.
- First-run hello screen: boot checks, projects dir, launchers and a default.
- Settings menu in the header; launchers and agent types edited in the database; launcher kind `hermes`.
- Daily report settings edited on **Settings → Daily report**.
- PRs are assigned to cards explicitly (`kanban_pr_assign`), never found by branch name or text.
- Alert when a board-started session fails to start.
- Approve buttons name the step they approve.
- `yaks` command line (`bin/yaks`, host Ruby ≥ 3.2): `server status`, `server logs`, `panel`, `env`, `doctor`.
- Board: left/right arrow click areas scroll the lists.
- Project page: the title stays pinned under the header while the page scrolls, on one line.
- Board: cards glide to their new place (agent moves, drops, filter and order changes) instead of jumping.
- Skins are files: `skins/<key>.yml` (Light, Dark and any added, e.g. Matrix), picked in the settings cog.
- Dictation: hold ⌥R / Alt+R in an open card (or click the mic) to talk a comment into the box, transcribed by the deployment's speech server (`dictation` in config/busyyaks.yml, `DICTATION_URL`); the key is picked on **Settings → Shortcuts**.
- Desktop app: `yaks desktop install --browser NAME` adds busyyaks to the app menu (Linux, the BSDs, macOS), or install it from Chrome or Edge; its own window, the icon's badge counts the cards waiting for you.
- Session boards: each agent session gets its own board, attached to no project (`kanban_session_board`), shown read-only on **Sessions**; idle boards are archived, never deleted.
- Hover a card mention (comments, the question and its option buttons, the agents rail, the waiting list, reports, notes) to see that card's details.
- **Today** page: commits, your commits, active repos, merged PRs per day; 53-week heatmap; unknown shown as `—`.
- Scanner: git log, status, upstream of every repo under the roots (read-only), failures shown beside the last good scan.
- **Projects** / project pages: branch, last commit, dirty, unpushed, notes, cards per column; create or clone a repo.
- [Backlog.md](https://github.com/MrLesk/Backlog.md) `backlog/` tasks shown on the board, read-only.
- Kanban board per repo from [busyyaks_agents_kanban_module](https://github.com/robertziel/busyyaks_agents_kanban_module): drag and drop, labels, checklists, due dates, attachments, shortcuts.
- Agents on the board: claim cards, ask the operator, flag external blockers, hand off into a gate with PR + CI + screenshots.
- Approval on green CI: gate handoff and Approve refused until the PR checks are green.
- Workflow v3: fixed column types, named transitions per board, agent review loops with counted rounds.
- Workflow graph editor, auto-laid out by [dagre](https://github.com/dagrejs/dagre).
- Launch and supervise agents in tmux from the browser (lead, worker, sub team, plain) with concurrency caps.
- Agents sidebar: every session worst first; a permission dialog becomes a question answerable from the browser.
- MCP server (HTTP, bearer token, local only): projects, commits, notes, reports, GitHub network, every `kanban_*` tool.
- Daily report written by a local LLM over MCP, every number computed and checked server-side; systemd timer.
- GitHub network: what the people you follow starred and followed, and your feed summarised.
- PR flags on cards: open / draft / merged, read from GitHub.
- Search (`⌘K`) over projects, cards, commits, reports; light and dark skins.
- Pluggable sign-in: `auth: none` for localhost or your own provider class.
- Database: SQLite (WAL, concurrent-writer safe) or PostgreSQL (`DATABASE_ADAPTER`); `bin/db-copy-sqlite-to-postgres`.
- Deployment as configuration: `.env` + `config/*.yml`, loud validation, no defaults ([docs/DEPLOY.md](docs/DEPLOY.md)).
- Quality gates: `scripts/ci/test.sh all` in Docker (RuboCop, ShellCheck, tests + coverage floor, tsc, ESLint, Prettier, vitest, audit, gitleaks); signed pre-commit hook.
- Community files: [SECURITY.md](SECURITY.md), [CONTRIBUTING.md](CONTRIBUTING.md), [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md), [NOTICE](NOTICE).

### Changed

- Only the operator's Launch makes a board's lead: `kanban_register` refuses a lead type, and no text tells a session started by hand to register itself.
- The lead agent type is labelled "Team lead" (its button "Launch team lead"); workers start only from the lead's spawn (the Launch bar no longer offers Worker). The unused Plain agent type is removed.
- Agent prompts say only who the session is; the board workflow lives in the skills alone.
- The writer replaces the old `/.busyyaks/` exclude line in every repo, so a project's `.busyyaks/skills/` can be committed with it.
- The dark skin is the default: a browser that has chosen no skin shows dark (was light); choosing Dark clears the stored choice, Light is stored. If you used Light before, pick it once in the settings cog. The installed app's window colour follows (`skins/dark.yml` `--bg`).
- "Needs you" no longer counts a gate card the operator already approved whose next step is its agent's (e.g. Awaiting merge after the final Approve, while the agent merges). It is shown apart: the board header and the Projects page say "N approved · agent on it", the card face "✓ approved · <owner> merging", the waiting widget a fourth ✓ "approved" segment (never in its total or the dock badge), `/api/waiting` lists it under `approved` (out of `total`), `/api/boards` and the board JSON count it as `approved`, the Agents sidebar row says "approved", and MCP `daily_facts` moves it from `human_check` to `approved`. A CI hold, a question for the operator or an external block wins over approved; an approved card with no owner session still waits for you.
- **Breaking:** the boot refuses a `config/kanban.yml` `theme` that leaves out any `--ak-*` token the vendored engine's CSS declares, naming each; add `--ak-working: var(--working)` and `--ak-step-overhang: 12px` (see `docs/DEPLOY.md` § The board theme).
- **Breaking:** a named `config/busyyaks.yml` `agents.collector` requires `tmux_timeout_seconds` (1..60) and `answer_timeout_seconds` (above 4 × the tmux one); `bin/launcher` refuses to start without them. See README § Agent sessions.
- **Breaking:** required `config/busyyaks.yml` `ci` (`max_pending_minutes: 1..1440`, `required: {owner/name: [contexts]}`); see `docs/DEPLOY.md` § CI checks.
- **Breaking:** required `config/busyyaks.yml` `terminal` (`public_host: allow | deny`, `max_open: 1..64`); see `docs/DEPLOY.md` § Terminals.
- **Breaking:** required `config/kanban.yml` `face_roles` and `avatar_url` (null allowed; boot refuses a config without them); copy them and the `--ak-face-type-*` theme colours from `config/kanban.example.yml`.
- CI runs `ruby`, `ruby-pg`, `frontend` and the new `flake` stage on the public runner's CPU count (`scripts/ci/runner.env`) as a Docker CPU quota. `flake` runs each test file a change touches `CI_FLAKE_REPEATS` times, in batches of `CI_RUNNER_CPUS` runs: a changed test file, and the tests that name a changed `lib/`, `bin/` or `cli/` file. Any other changed path (e.g. `CHANGELOG.md`, docs, config) or a deleted one repeats the whole suite; an integration test that reaches a lib file only through the app is repeated only then.
- Code reads the time only through `Busyyaks::Clock`; a test stubs it, and never sleeps or waits with a timeout itself (`test/support/wait.rb`, `test/unit/no_real_clock_test.rb`).
- CI audits `main` daily; a red run opens the issue "Daily CI red on main".
- **Breaking:** `.env` requires `TEST_WORKERS` (every `docker compose` command reads it); `scripts/ci/test.sh audit` requires `CI_GITHUB_READ_TOKEN` and `CI_GITHUB_CACHE_DIR`.
- **Breaking:** `scripts/ci/test.sh flake` (and so `all`) requires `CI_BASE_REF`; `ruby`, `ruby-pg`, `frontend` and `flake` require a Docker host with at least `CI_RUNNER_CPUS` (4) CPUs whose daemon applies `--cpus` (a rootless dockerd needs the cpu controller delegated); see `CONTRIBUTING.md` § Tests.
- GitHub PR-state reads are conditional (an unchanged PR answers 304 and costs no rate limit); when the token's rate limit is used up, the CI-check and PR-state polling pauses until GitHub's reset, each waiting card says so, and `/github` shows each tick's calls, 304s, the limit left and the pause.
- **Lead-first boards:** a board starts with its lead (the Launch button, never automatic) and only the lead starts its workers and sub team; busyyaks starts no session on its own and never relaunches a dead lead — the board says "no lead: press Launch" and an alert names the lead's end. Each session runs in its own systemd user scope. See `docs/DEPLOY.md` § Lead-first boards: upgrading a deployment.
- A card's PRs are a list, any number per role and repo: `kanban_pr_assign` adds, `kanban_pr_unassign` (or the × on the card's PR row) removes with a reason, kept as a struck row; a PR of a repo its role does not take, or one already on another card, is refused at assign.
- Approve on a PR that conflicts with its base records the approval and asks the owner to rebase, re-run CI and merge, instead of refusing.
- Workflow editor: a top-to-bottom flowchart — a card per column with its type's icon, right-angle connectors with the transition name on the line.
- Board header: one control height; the Workflow button shows a miniature of the workflow beside its label.
- Attachments: one row of miniatures, newest first, each linked to its comment.
- Project page: the tmux sessions as status lanes (needs you · working · quiet) with live agent status, and a compact launch bar.
- Agents sidebar: compact rows — the name gets the width, the state is one word, card tags are never cut.
- Today page: compact blocks, today's changes and pending work first.
- Waiting widget: counters per kind (to answer, to review, external).
- Card dialog: the actions that move a card stick to the bottom of the dialog.
- Install and first start: `bin/setup` writes the secrets and lists what is left, `bin/setup check` validates `.env`, every service has a healthcheck; README Quickstart rewritten.
- **Breaking:** the services' timing moved from `.env` to Settings → Runtime: remove `SCAN_INTERVAL_SECONDS`, `WRITER_SYNC_SECONDS`, `GITHUB_INTERVAL_SECONDS`, `GITHUB_CI_INTERVAL_SECONDS`, `NOTIFIER_INTERVAL_SECONDS`, `NOTIFIER_WATCH_SECONDS`, `WATCHDOG_GRACE_SECONDS` (`bin/setup check` refuses them; `bin/runtime-settings import-env < .env` carries their values over).
- **Breaking:** required `config/busyyaks.yml` `launch.scopes` (`{lead_oomd: avoid | none, session_memory_max: <n>K|M|G | null}`, or `null` without a systemd user manager).
- **Breaking:** required `config/busyyaks.yml` `skills` (`{max_bytes, max_start_bytes, project: allow | deny, local_dir}`); see `docs/DEPLOY.md` § Skills.
- **Breaking:** required `config/busyyaks.yml` `github_hook` (`none`, or `{max_body_bytes, wake_seconds}`) and `.env` `GITHUB_WEBHOOK_SECRET` (empty with `none`, at least 32 characters when on).
- **Breaking:** required `config/busyyaks.yml` `updates` (`{remote, branch, tags, channel: tags | branch, check_minutes}`); see `docs/DEPLOY.md` § Updates.
- **Breaking:** required `config/kanban.yml` `progress_watch` (`{stale_minutes}`, or `null` = off).
- **Breaking:** a new compose service `writer`: start it with the others (`docker compose up -d web mcp scanner github notifier writer`).
- **Breaking:** launchers and agent types moved from `config/kanban.yml` to the database; migrate per `docs/DEPLOY.md` § Agent settings.
- **Breaking:** required `config/busyyaks.yml` `launch.commands`: the allowlist of whole invocations a launcher may be.
- **Breaking:** daily report settings moved from `config/busyyaks.yml` to the database; migrate per `docs/DAILY-REPORT.md` § Moving off config/busyyaks.yml.
- Daily report: a day with no runnable settings posts one `NOT CONFIGURED` report saying why; a settings change re-installs the timer at the next tick.
- **Breaking:** required `config/busyyaks.yml` `dictation` (`none`, or the speech server's model and limits) and `.env` `DICTATION_URL` / `DICTATION_TOKEN` (empty when `none`); see `docs/DEPLOY.md` § Dictation.
- Board: cards that wait for the operator are highlighted with a needs-you badge.
- Board: a dragged card near the edge scrolls the lists sideways, with edge shades.
- The operator's drag is never stuck behind the green-CI gate.
- Projects page: compact rows, sessions shown once, card layout on phones and tablets.
- Agent comments: the review header renders as a badge strip; GitHub PR / issue / commit URLs as chips.
- Links to other servers open in a new tab.
- Blocked externally no longer counts as waiting for the operator.
- PR flags read the card's assigned PR from its metadata, whatever the branch name.
- Shipped agent prompt: the QA and Reviewer subagents an agent starts run on haiku.
- README intro: your local agent agency; install and usage text updated.

### Fixed

- A handoff or approval right after GitHub's CI was read green no longer gets refused "CI not read yet" because its request had just aged out of the poll window: a read made within the last 3 poll intervals is used as it is.
- Setup wizard: the projects dir step changes the dir — picked in a host dir browser, checked, then applied (the services restart on it).
- Approve is never refused "not read yet" for a card waiting in a gate: its PR checks are kept read; `/github` names a gated card whose reads went stale.
- A link the browser cannot parse is left as written instead of blanking the card.
- Header nav fits phones: it scrolls in its own row, never the whole page sideways.
- Scan errors name an orphaned worktree by its host path and git dir.
- Launcher: a launch whose claude never comes up fails (422), the session is killed and its cards released.
- Launcher start check never refuses before `launch.start_seconds`.
- Scanner: one project per repo — linked worktrees are never projects.
- First approval step read off its own gate's handoff and approve entries.

### Security

- Picomatch 4.0.7 plus the ReDoS fix of an open upstream PR (GHSA-fc5q-39xc-vjpf; no release fixes it), vendored as `4.0.8-busyyaks.0`.
- Puma 8.1.1 (bundle-audit advisories on 8.0.2).
- `auth: none` boots only with `allow_unauthenticated: true` and logs a banner on every boot.
- Session cookie always `HttpOnly`; `Secure` / `SameSite` from `.env`, validated at boot; sign-in redirects to local paths only.
- Host allowlist + Origin check against DNS rebinding.
- MCP on loopback only; refused tokens logged; any `Origin` header refused.
- Daily-report agent limited to two exact git commands in repos under the projects root.
- CI passes GitHub tokens through a pipe, never on a command line.
- Launcher socket private (umask); git `safe.directory` scoped to the mounted repos.
- Credentials stripped from stored remote URLs; Markdown rendered with raw HTML dropped.

[0.6.0]: https://github.com/robertziel/busyyaks/releases/tag/v0.6.0
[0.5.0]: https://github.com/robertziel/busyyaks/releases/tag/v0.5.0
[0.4.0]: https://github.com/robertziel/busyyaks/releases/tag/v0.4.0
[0.3.1]: https://github.com/robertziel/busyyaks/releases/tag/v0.3.1
[0.3.0]: https://github.com/robertziel/busyyaks/releases/tag/v0.3.0
[0.2.0]: https://github.com/robertziel/busyyaks/releases/tag/v0.2.0
[0.1.0]: https://github.com/robertziel/busyyaks/releases/tag/v0.1.0
