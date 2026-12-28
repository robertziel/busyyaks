# Deploying busyyaks

busyyaks binds every port to `127.0.0.1`. **The default is localhost only:** run it on the machine where you work
and open it in the browser there. You need no reverse proxy, no TLS and no `deploy/` file for that.

| Mode | Who reaches the dashboard | What you set up | `.env` "Reverse proxy" keys |
|---|---|---|---|
| **1. Localhost** (default) | browsers on this machine (or through your own SSH tunnel) | nothing beyond the [Quickstart](../README.md#quickstart) | leave empty |
| **2. Same-host nginx + TLS** | anyone who can reach the host on 443 (the sign-in gate still applies) | nginx on the busyyaks host | `PUBLIC_HOST`, `TLS_CERT_PATH`, `TLS_KEY_PATH`, `PROXY_UPSTREAM` |
| **3. Tunnel to a public proxy host** | same as 2, but the busyyaks host needs no public IP or open port | frpc on the busyyaks host, frps + nginx on a public server | all of mode 2, plus `FRPC_SUBDOMAIN` |

Every mode is **web only**: the MCP port (`MCP_HOST_PORT`) is never proxied or tunnelled. Agents reach it on
`MCP_HOST` (`.env`, a loopback address). Sign-in is the auth provider in `config/busyyaks.yml` `auth` ([Sign-in](../README.md#sign-in)): mode 1
may run `provider: none` with `allow_unauthenticated: true` (no sign-in; every boot logs `AUTH DISABLED`); modes 2 and 3 expose the dashboard, so they need a provider that signs people
in — with `none`, anyone who reaches the host is the operator. A provider talking to an external identity service must
have it allow the origin the browser uses: `http://127.0.0.1:<WEB_HOST_PORT>` in mode 1, `https://<PUBLIC_HOST>` in
modes 2 and 3. The session cookie's `Secure` flag is `.env` `SESSION_COOKIE_SECURE`: `false` in mode 1 (plain http),
`true` in modes 2 and 3 (the browser talks https to nginx).

### Hosts the web app answers (DNS rebinding)

A page on another site can re-resolve its own name to `127.0.0.1` ("DNS rebinding"); the operator's browser then
treats it as same-origin with busyyaks and could read the CSRF token and drive the operator API — launches, comments
typed into agent sessions, dialog answers. Its requests still carry `Host: <its name>`, so the web app
(`lib/busyyaks/host_guard.rb`, in front of every route and asset) answers only these Hosts and refuses every other one
with **421**, before any handler runs:

| Host | origin | from |
|---|---|---|
| `127.0.0.1:<WEB_HOST_PORT>`, `localhost:<WEB_HOST_PORT>` | `http://…` | mode 1, an SSH tunnel on the same local port, QA |
| `<PUBLIC_HOST>` (when set) | `https://…` | modes 2 and 3 (nginx forwards `Host: <PUBLIC_HOST>`) |

A mutation (anything but GET/HEAD) that sends `Origin` — or, without it, `Referer` — must name its Host's own origin
(above), else **403**; the CSRF token is checked behind it either way. `X-Forwarded-Host` is never read. Both values are
`.env` keys with no default: `WEB_HOST_PORT` required, `PUBLIC_HOST` present (empty = loopback only); a missing or
malformed one stops the boot. `provider: none` with a non-empty `PUBLIC_HOST` stops the boot too: no sign-in answers
loopback only. An SSH tunnel must keep the port (`-L <WEB_HOST_PORT>:127.0.0.1:<WEB_HOST_PORT>`): another local port
is another Host, refused.

## 1. Localhost (default)

```bash
docker compose up -d --build web mcp scanner github notifier writer
```

Then open `http://127.0.0.1:<WEB_HOST_PORT>` in a browser.

To reach it from another machine without exposing it, use an SSH tunnel:
`ssh -L <WEB_HOST_PORT>:127.0.0.1:<WEB_HOST_PORT> <busyyaks-host>`, then open `http://127.0.0.1:<WEB_HOST_PORT>`
on the machine you ran ssh from.

## Rendering the proxy files (modes 2 and 3)

`deploy/` holds templates only: `nginx-busyyaks.conf.template` and `frpc-busyyaks.ini.template`. Each `{{NAME}}`
placeholder is filled from `.env` by `bin/render-deploy`, which writes to `deploy/rendered/` (gitignored), so your
hosts, ports and certificate paths never enter the repo.

```bash
bin/render-deploy          # every template (mode 3)
bin/render-deploy nginx    # only the nginx vhost (mode 2); `frpc` = only the tunnel block
```

A file from an earlier run that this run did not render stays in `deploy/rendered/` and is listed as such.
`deploy/rendered/` is kept out of git (`.gitignore`) and out of the Docker images (`.dockerignore`).
Values must be plain: `# comment` after a value is dropped and `"…"` / `'…'` quotes are removed, as compose does. A value
with `$` (interpolation), a backslash escape, an unclosed quote or a quote inside it is refused, naming the key. Each value
is also checked for its shape before it is written: `PUBLIC_HOST` a hostname, `FRPC_SUBDOMAIN` one DNS label,
`PROXY_UPSTREAM` `host:port` (hostname, IPv4 or `[IPv6]`), `WEB_HOST_PORT` and every port 1-65535, the TLS paths absolute with no spaces, `;`, braces, quotes or `$`.

If a placeholder has no value in `.env`, it exits 1 with the name (`nginx-busyyaks.conf.template: missing in .env:
PUBLIC_HOST`) and writes nothing. It never uses a default.

| Placeholder | From | Notes |
|---|---|---|
| `PUBLIC_HOST` | `.env` | the hostname nginx serves (`server_name`) |
| `TLS_CERT_PATH`, `TLS_KEY_PATH` | `.env` | certificate and key on the proxy host (e.g. certbot's `/etc/letsencrypt/live/<host>/…`) |
| `PROXY_UPSTREAM` | `.env` | `host:port` nginx forwards to: mode 2 `127.0.0.1:<WEB_HOST_PORT>`; mode 3 frps' `vhost_http_port` |
| `FRPC_SUBDOMAIN` | `.env` | mode 3: the subdomain under frps' `subdomain_host` (the frpc template also uses `PUBLIC_HOST`, which must equal `<FRPC_SUBDOMAIN>.<subdomain_host>`) |
| `WEB_HOST_PORT` | `.env` | the frpc `local_port` (same value compose publishes) |
| `NGINX_MAX_BODY` | derived | `ceil(ATTACHMENT_MAX_BYTES / 1 MiB) + 5` MiB, so card uploads are not cut off by nginx's 1m default. Never set it in `.env` (refused); a non-numeric `ATTACHMENT_MAX_BYTES` is an error naming it |

Templates target nginx with HTTP/2 (`listen 443 ssl http2`; nginx ≥ 1.25.1 logs a deprecation warning) and frp's INI
client format (frp 0.52+ still reads it and logs it as deprecated).

## 2. Same-host nginx + TLS

```bash
# .env: PUBLIC_HOST=dash.example.com, TLS_*_PATH=…, PROXY_UPSTREAM=127.0.0.1:<WEB_HOST_PORT>
bin/render-deploy nginx
sudo cp deploy/rendered/nginx-busyyaks.conf /etc/nginx/sites-available/dash.example.com
sudo ln -sf /etc/nginx/sites-available/dash.example.com /etc/nginx/sites-enabled/
sudo nginx -t && sudo systemctl reload nginx
```

The app's own gate (the auth provider, asked on every request) is the access control. A provider whose browser flow
POSTs a token exchange cannot pass an HTTP basic-auth prompt, so do not put one in front of the vhost.

## 3. Tunnel to a public proxy host (frp)

This is the setup for a box at home or behind NAT: the busyyaks host runs `frpc`, and a public server runs `frps`
(with `subdomain_host`) and nginx.

**frps routes by the Host header.** nginx forwards `Host: <PUBLIC_HOST>`, so `PUBLIC_HOST` must be
`<FRPC_SUBDOMAIN>.<frps subdomain_host>` (e.g. `busyyaks.home.example.com` with `subdomain_host = home.example.com`).
Anything else gets frps' 404.

```
browser ─https─▶ nginx (public server, PUBLIC_HOST) ─▶ frps vhost_http_port (= PROXY_UPSTREAM)
                                   ─tunnel─▶ frpc (busyyaks host) ─▶ 127.0.0.1:WEB_HOST_PORT
```

```bash
# .env: mode 2's keys with PROXY_UPSTREAM=127.0.0.1:<frps vhost_http_port>, plus FRPC_SUBDOMAIN=busyyaks
bin/render-deploy
# busyyaks host: append deploy/rendered/frpc-busyyaks.ini to frpc.ini, restart frpc
scp deploy/rendered/nginx-busyyaks.conf <public-server>:/tmp/
# public server (root): cp /tmp/nginx-busyyaks.conf /etc/nginx/sites-available/<PUBLIC_HOST>, then the ln + reload of mode 2
```

## The host launcher and the daily report's token

| | |
|---|---|
| socket | `bin/launcher` (systemd `--user`, `deploy/install-launcher.sh`) listens on `$LAUNCHER_RUN_DIR/launcher.sock` (mode 0600, the dir 0700; its clone logs live there too). `.env` `LAUNCHER_RUN_DIR`: absolute, outside (and not around) `PROJECTS_ROOT` and the checkout — containers mount those, and a `:ro` mount does not stop a `connect()` to a socket — owned by `HOST_UID`; the launcher and the installer refuse anything else (`LauncherRules.run_dir!`): the path as written must be its real path (no symlink anywhere in it — compose mounts the path as written), its parent must be owned by `HOST_UID`, and no ancestor may be writable by group / other (a sticky `/tmp` included); an existing dir owned by another uid or open to group / other is refused, never repaired. The launcher creates it 0700 at start. Compose mounts it at `/launcher` into **web · mcp · notifier only**, `create_host_path: false`. It is a **persistent** dir, e.g. `~/.local/state/busyyaks/run` written out. Across a launcher restart or a reboot (daemon restart) those three keep running or come back by their restart policy, and the launcher replaces the stale socket in the same dir when it starts. Calls fail with ECONNREFUSED until then, and nothing needs the operator (checked in a throwaway dind: daemon restart → `running restarts=0`, `ok` once the launcher is up). A dir that does not exist stops them: `bind source path does not exist`, and Docker does not retry that (create it, then `docker compose up -d`) |
| collector | `bin/collector` (systemd `--user`, `deploy/install-collector.sh`; README § Agent sessions) writes `config/busyyaks.yml` `agents.collector.snapshot` and listens on `read_socket` (0600), both in one dir it creates 0700 under the same rule as `LAUNCHER_RUN_DIR` (`LauncherRules.run_dir!`) and outside `LAUNCHER_RUN_DIR` too: its `send` types into sessions, so no container mounts it — only the host launcher reads it. It reads this uid's tmux servers only and `/proc` stat / cmdline / cwd / exe, never a process environment; what leaves is the snapshot's allowlisted fields, never a pane's contents or its argv as such — only the model and effort read from it, shape-checked (`screen` answers the launcher alone). `send` pastes only into a pane whose snapshot agent still runs (same pid AND start time), never while a dialog is on its screen, the text stripped of control characters and handed to tmux through stdin |
| git | the git busyyaks runs in a repo it does not control (scanner, launcher, MCP churn) carries `Busyyaks::SafeGit`'s flags: defence in depth, **not a boundary**. A repo's config can name programs in ways no flag list covers (known: a filter whose name holds `=`). Isolating that git is a separate design |
| daily token | `MCP_REPORT_TOKEN` (≥ 32 chars, ≠ `MCP_TOKEN`): `bin/daily-report`, `deploy/install-daily-timer.sh` and the runner use it; it lists and calls only `McpServer::REPORT_TOOLS` |

Upgrading a deployment whose socket was `./data/run/launcher.sock` — every config / env key first: the launcher and
every container refuse to start while one is missing:

```bash
openssl rand -hex 32                              # → .env MCP_REPORT_TOKEN=<it>
printf '\nLAUNCHER_RUN_DIR=%s\n' "$HOME/.local/state/busyyaks/run" >> .env   # persistent; outside PROJECTS_ROOT and the checkout
printf '\nLAUNCHER_STATE_DIR=%s\n' "$HOME/.local/state/busyyaks/launcher" >> .env   # § Folder trust; outside every container mount
$EDITOR config/busyyaks.yml                       # owner_remotes: host/owner prefixes ("github.com/you/"); an old
                                                  # substring entry ("you/") now stops the boot: it could never match;
                                                  # add  launch: { trusted_paths: [/projects/<repo>, …] }  (repo roots
                                                  # you trust; [] for none; § Folder trust)
                                                  # and  launch: { start_seconds: 30 }  (required,
                                                  # 1..600: how long a launch waits for its agent to
                                                  # come up; missing → the launcher refuses to start)
deploy/install-launcher.sh                        # creates both dirs (0700), restarts the launcher on the new socket
docker build -t busyyaks:local . && docker compose up -d --no-build web mcp notifier scanner github   # new mounts + env
# ("dependency failed to start": web was not healthy in time — a long migration; run the same `up` again once /up answers)
deploy/install-daily-timer.sh                     # the timer, checked with the new token
rm -rf data/run                                   # the old socket dir: nothing reads it any more
```

### Remaining risks

| | |
|---|---|
| shared database | scanner and github write the database by design (scan results, GitHub snapshots), with the same file / server as web, mcp and notifier. What is typed into a session is a `card_pings` row the notifier delivers; busyyaks writes those only through the engine's `Store` (`test/unit/ping_writers_test.rb`), never from collector data. A collector that is itself compromised (code execution in its container) can still write that row: the database is one trust zone. Per-service database credentials would split it. Open |
| daily runner's git | the runner's `git -C <repo> …` runs on the host, driven by a model that reads untrusted text, with SafeGit's environment only (pager `cat`, `diff.external` blanked). A repo-config `diff.<x>.textconv` (`log -p`), `diff.<x>.command` (`--ext-diff`) or `filter.<x>` (`status`) still runs there as the operator. Open |
| git on untrusted repos | busyyaks runs the git CLI on repos it does not control in: the scanner container, **mcp** (the full scan through `scan_now` — the operator's own `MCP_TOKEN` only — and, under the daily report's token too, the daily facts' churn and the report rendering's card links in `check_report` / `post_report`) and **web** (the kanban engine's card links: plain git, without SafeGit's flags), and on the host in the launcher. SafeGit's flags are defence in depth only. A program a repo's own `.git/config` names in a way the flags miss (known: a filter name holding `=`. A promisor lazy fetch is turned off by `GIT_NO_LAZY_FETCH=1` plus `protocol.allow=never` and `protocol.<file|ssh|git|http|https|ext>.allow=never` in command scope (a repo's own `protocol.<name>.allow=always` beats the bare `protocol.allow`, not the named keys) — set by SafeGit for its own calls and, for every git in the containers including the engine's card links, in docker-compose.yml's `x-app` environment; on the host the launcher's git gets them from SafeGit; still only flags) runs with that process's access. mcp and web hold the launcher socket, so for them that is a path to the host (launch / type into a session as the operator); the scanner and github containers do **not** mount the socket (`test/unit/compose_test.rb` `test_launcher_socket_reaches_only_web_mcp_and_notifier`) but write the database (see shared database). Open, and a blocker for the beta: reading repos with a library that runs no repo-configured program (libgit2) removes this from mcp, web, the scanner and the launcher |
| dialog answers | the launcher's `answer` op presses a key on any dialog a session shows — Claude Code's folder-trust prompt included — when the caller sends the dialog's current hash, which its `dialog` op returns. The web UI calls it for the operator only, but any client of the launcher socket (web · mcp · notifier, and code running in them) can call both ops: a prompt "left for the operator" is not a boundary against those containers. The socket mount is the boundary (§ git on untrusted repos). Open |
| checkout under PROJECTS_ROOT | the `writer` container mounts `PROJECTS_ROOT` read-write. Every repo under it — its `.git/config` and `.git/hooks`, which the host's git and the agents run — and a busyyaks checkout inside it (`bin/launcher`, `bin/yaks`, `deploy/*.sh`, `.env`) are writable from that container: code the host runs. Keep the checkout outside `PROJECTS_ROOT` to close it; narrowing the writer to `<repo>/.busyyaks/` (`workflow.yml`, `skills/agents/<type>.md`) + `.git/info/exclude` is a follow-up. Open |
| a hung git | a repo whose `.git` holds a FIFO (or anything git blocks reading) hangs the git that reads it, with no per-git timeout: the scanner's whole scan, a `scan_now` or churn in mcp, and the request in web (the kanban card links) that reads that repo. Open until repos are read with a library instead of the git CLI |
| terminals | an open terminal shows the agent's screen to the browser, and in control types into it as the operator. The checks are the web's session + Origin + registration and the launcher's running-agent check; the launcher cannot read the database, so any client of the launcher socket (web · mcp · notifier, and code running in them) can call `attach` on any running agent session — the socket mount is the boundary, as for dialog answers. `attach` adds reading the screen to what such a client already has: `notify` types up to 8000 characters + Enter into any running agent session and `stop` ends one, with no registration check either (the launcher reads no database: every service writes it, so a row there would be no proof). Through `PUBLIC_HOST` only with `terminal.public_host: allow`. Open |

## Agent settings (launchers + agent types) and the command allowlist

the launchers (the commands that start an agent session) and the agent types live in the database (table
`agent_settings`, one row per saved revision, the newest is current), edited on **Settings → Agents & launchers**
(the header's cog). `config/kanban.yml` no longer holds them — a file that still has `launchers` / `agent_types` stops
the boot with the steps below.

- **Allowlist** — `config/busyyaks.yml` `launch.commands` (required): the whole INVOCATIONS a launcher may be on this
  host, each exactly `{kind, command, args, via_shell}`, e.g.
  `- { kind: claude_code, command: claude, args: ["--permission-mode", "bypassPermissions"], via_shell: false }`.
  A launcher must equal one entry: the Settings page offers only these (a dashboard user picks one and names it), a
  save of anything else is refused (422), and `bin/launcher` refuses to start one (it rebuilds the engine config from
  the revision each launch carries and checks it again). So no dashboard user can add an argument you did not list —
  a `--settings` with hooks, an `--mcp-config`, a permission mode. A host file, read-only in the containers. Never list
  a shell or an interpreter (`bash`, `sh`, `python`) as a command. What stays editable on the page is the model id
  (the engine's model alphabet: no option can hide in it) and the prompt, which is ONE argv word and refused when it
  starts with `-` (as a template and as rendered), so it cannot become an option of the command either: it is what
  the session is told, the reach a card comment to that session already has. After an edit:
  `deploy/install-launcher.sh` (the launcher reads it at start) and restart web.
- **Cards per session** — an agent type's optional `max_cards` (Settings → Agents, "open cards per session"; absent = no
  cap; an integer >= 1; never on a lead type) caps the OPEN cards (not archived, not in a done / cancelled column) one
  session of the type owns. The shipped worker and presets say 1: one worker per card. At its cap a
  session's next `kanban_create` leaves the card ownerless (the lead hands it to a worker, `waiting for a worker`), and
  a `kanban_claim`, an owner pick, a `kanban_spawn` for several cards or an adoption beyond it is refused (422).
  An existing deployment adds `max_cards: 1` to its worker type on the page (or `bin/agent-settings import`).
- **Kinds** — `claude_code` (Claude Code: `--model`, the prompt, `--remote-control <session>` last; the launcher checks
  that process came up) or `hermes` (Hermes Agent, args `[chat]`: `-m <model>`, `-q <prompt>`; no remote control —
  the launcher checks the pane runs the command, so a hermes launcher must not be `via_shell`), `codex` (Codex CLI:
  `-m <model>`, the prompt positional), `opencode` (OpenCode: `--prompt <prompt>`, the model in its per-run config —
  its TUI has no model flag), `pi` (Pi: `--model <provider/id>`, the prompt positional) or `agy` (Antigravity CLI:
  `--model <model>`, `-i <prompt>`). None of the last five has
  remote control: the launcher checks the pane runs the command, then the session's own proof below (§ Skills).
  README § Harnesses: bring your own lists what each one supports.
- **Moving an existing deployment** — ONE maintenance window: the old code refuses the new `launch.commands` key and
  the new code refuses the old `launchers` / `agent_types` keys, so nothing may restart between the edits and the new
  image being up. In this order:
  1. back up the database (§ The database) and both files:
     `cp config/kanban.yml data/backups/kanban-pre-agent-settings.yml; cp config/busyyaks.yml data/backups/busyyaks-pre-agent-settings.yml`;
  2. build the new image (`docker build -t busyyaks:local .`) — nothing restarts yet;
  3. stop what starts sessions: `docker compose stop notifier` and `systemctl --user stop busyyaks-launcher`;
  4. add `kind: claude_code` to each launcher in `data/backups/kanban-pre-agent-settings.yml` (the copy that gets imported);
     add `launch.commands` to `config/busyyaks.yml`: one entry per launcher in that copy, its exact
     `{kind, command, args, via_shell}`; delete `launchers:` and `agent_types:` (with their comments) from
     `config/kanban.yml`;
  5. `docker compose up -d --no-build web` (it migrates: the first revision is the template, plain `claude`), then
     `docker compose exec -T web bin/agent-settings import < data/backups/kanban-pre-agent-settings.yml`;
  6. `docker compose up -d --no-build mcp scanner github notifier` and `deploy/install-launcher.sh` (the launcher on
     the new code); Settings → Agents & launchers shows the imported revision and the argv of every type × launcher.
- **Rollback** — inside the window, before step 6: restore the two backed-up files and the database backup, then
  `docker compose up -d` the previous image and `deploy/install-launcher.sh` from the previous checkout. After the
  window: `bin/agent-settings show > data/backups/agents-<date>.yml` first (the launchers + agent types as YAML) — the
  migration's `down` drops the table and every revision; put them back into `config/kanban.yml` (without `kind`, which
  the old engine refuses) and drop `launch.commands` from `config/busyyaks.yml`.

## The board theme (`config/kanban.yml` `theme`)

Every `--ak-*` token the vendored engine's `frontend/src/vendor/agents_kanban/styles/kanban.css` declares in a
`.ak-root` rule must have a value in `theme`. At boot `Busyyaks::Kanban.check_theme!` reads the token list from that
CSS and refuses to start (web, mcp, notifier) naming each missing token — the board never falls back to the engine's
built-in colours. `config/kanban.example.yml` maps them all; a re-vendor that adds a token adds it there too.

**Upgrading to the working glow**: before the restart, add these two lines under `theme:` in the live
`config/kanban.yml` — without them the boot is refused:

```yaml
  --ak-working: var(--working)
  --ak-step-overhang: 12px
```

## Models per harness

Every agent type and every subagent role runs a model chosen per launcher (= harness: a Claude Code launcher, one
backed by a self-hosted model server, and `hermes` are different harnesses with different model ids). Nothing picks a model for you — except a type left unset on a launcher whose harness picks its own: the engine passes no model flag and the harness starts its live default (a gateway's served model, the CLI's own default).

| level | where | edited on | tool |
|---|---|---|---|
| a launcher's model ids | `launchers[].models` (the ids that harness runs) | Settings → Agents & launchers → Launchers | `bin/model-settings show \| import` |
| global, per agent type | `agent_types[].model` = `{launcher: id \| null}` | the type's drawer — the chip names the harness default when unset | same |
| global, per subagent | `subagents[]` = `{key, model: {launcher: id}}` (qa, reviewer, critic, security, design, audit, supervisor, implement) | Settings → Agents & launchers → Subagent models | same |
| per project | table `project_models` (revisions; newest = current) — only the pairs it overrides, always an id | a project's Settings tab → Models (Clear = back to global) | `bin/model-settings show \| import --project <slug>` |

- Effective model = the project's override, else the global one. `bin/launcher` passes it (`--model` / `-m`) when set, and writes
  each subagent's id into the skills a session gets (a skill names a role as `{{model_arg:<role>}}` — the Agent tool's
  `model: "<id>"` clause — or `{{model:<role>}}`, the bare id; one that names a
  model is refused by `lib/busyyaks/skills.rb` — any layer, a project's `.busyyaks/skills` included, and prose too:
  a skill that writes `opus`, `sonnet`, `haiku` or a `claude-<name>-<n>` id anywhere is refused at launch, naming it).
- A type's model is `null` on a launcher of kind `claude_code` / `hermes` / `codex` / `pi` / `agy` when you leave it unset
  (the harness picks its own — the engine passes no model flag). A subagent's model is never `null` (unset: refused).
  On a `claude_code` launcher it may be `@session` (Settings: *session's model*, an explicit pick — never what an
  unset role becomes): `{{model_arg:<role>}}` is written as "no `model` argument", so the role runs the session's own
  model — with the type `null` too on a gateway launcher, nothing pins an id the gateway may stop serving. A skill's
  bare `{{model:<role>}}` of such a role has nothing to write and refuses the launch, naming it. `@session` on any
  other kind is refused at save and at launch; a project override is always an id. An opencode
  type is never `null` either: OpenCode hands its model to the host in the per-run config
  (`OPENCODE_CONFIG`), so a missing model cannot launch — the save is refused.
- A model id is a letter or digit, then letters, digits and `. _ : / -` (≤ 81 chars): `opus`, `qwen3.8:latest`,
  `Qwen/Qwen3.8-27B` pass; a leading `-` or `/` never does (no option or absolute path hides in one; no path is built from an id).
- A launcher's `models` is the list you type: busyyaks never asks the harness, so an id it cannot run (a typo) is
  accepted on save and fails in the harness at launch.
- Refused: a type × launcher left unset on an opencode launcher; a subagent × launcher with no model, or `@session` off `claude_code`, an id not on that launcher's
  `models`, an override for an unknown type / role or with a blank id; a launch whose pair has no model (before tmux starts).
  A type × launcher with no model on a harness that picks its own is accepted and runs the harness's own pick.
- **Upgrading**: the migration adds `models: []` to every launcher and the seven subagent roles with no model — so
  every launch is refused, naming the pair, until the models are set (a type left unset on a harness that picks its
  own runs that harness's default; on an opencode launcher it is refused). In the same window, before starting the
  launcher: `docker compose exec -T web bin/model-settings show > data/backups/models-<date>.yml`, fill the ids
  (`config/agents.template.yml` shows the shape: Opus for lead and worker, Sonnet for the rest, Haiku for the
  supervisor), `docker compose exec -T web bin/model-settings import < that file` (the file carries all three keys, `harnesses`,
  `types` and `subagents`: one that lacks any is refused); or set them on the Settings page.
  Rollback: the migration's `down` restores the previous agent-settings revision (refused once a later one exists) and
  drops `project_models`.
- **Upgrading to the implement role**: the migration adds the `implement` role (the subagent that writes the code from the
  worker's plan) with no model — every launch is refused, naming it, until it is set: Settings → Agents & launchers →
  Subagent models (the template: Sonnet), or `bin/model-settings import` as above. Rollback: its `down` restores the
  previous revision while nothing was saved after it.

### Comment metrics

Each agent comment shows a chip with its run's model and tokens (a click grows the chip into one box over the comment with the details; the chip, ×, Escape, a click elsewhere or a resize folds it), and a chip above the activity sums the runs of the card's agent comments per model (work that wrote no comment is not in it). `bin/collector` reads them
off Claude Code's transcripts in `agents.collector.transcripts`, `bin/launcher` answers them (`comment_metrics` op) and
the notifier sets them on the comments every watch pass (engine v20 `card_activity.metrics`, migration
`20261230744001`). **Upgrading**: add `transcripts: [<home>/.claude/projects]` (plus one entry per other
`CLAUDE_CONFIG_DIR` a launcher runs with; `[]` = no chips) under `agents.collector` in `config/busyyaks.yml` BEFORE
restarting — the services and the host programs refuse the config without it — then `deploy/install-collector.sh`
(its first snapshot waits on that read: the install waits while the same collector process runs, ≤ 300 s)
and `deploy/install-launcher.sh`. Hermes writes no such transcript: its comments get no chip. A run is set only on a
comment of the card, by the author, its `kanban_comment` call named (comment ids are one database's: another
deployment reading the same config dir never sets this one's); a transcript line over 8 MiB is skipped and its run's
counts are `—`. Rollback: the
migration's `down` drops the column.

### Agent usage

What every agent session busyyaks started (and its subagents) spent — tokens by kind (input, output, cache read, cache
write), messages and tool calls, per model and minute — is read by `bin/collector` off the same Claude Code transcripts as
the comment metrics above, written (at most once a minute) to its own file `usage.json` beside the snapshot (0600), served by
`bin/launcher` (`usage` op) and stored by the notifier's watch pass in `agent_usage` (migration `20261231929000`) with the
project, the agent type, the card the session owned and the NAME of the column the card was in. Only a session busyyaks
started is read (a transcript whose session id no `by_` session's Claude Code record names is never opened), and nothing of a
transcript but the numbers, the model name and a subagent's busyyaks role leaves the host. Hermes, Pi, OpenCode and Codex
write no such transcript: their sessions are listed on the page as "tokens not reported", never as 0.
**Upgrading**: add the required key `usage: { retention_days: 30 }` (1..3650; rows older than that are deleted) to
`config/busyyaks.yml` together with the update, before anything restarts: the new version refuses to boot without it
("missing keys: usage"), the old one with it ("unknown keys: usage"). Then `deploy/install-collector.sh` and
`deploy/install-launcher.sh` (the old programs have no `usage` op: the notifier logs "agent usage: ..." each watch pass
until they run). The first pass stores the collector's whole 48 h window; nothing earlier exists to read. Rollback: the
migration's `down` drops the table; remove the `usage` key before the older version starts.

## Lead-first boards: upgrading a deployment

A board starts with its lead (the Launch bar, never automatic) and only the lead starts its team (`kanban_spawn`).
The lead key is a guard against cooperative agents starting sessions without their lead, not authentication: every
agent shares one MCP bearer and can name any tmux session (binding a caller needs per-session MCP tokens).
Nothing restarts a lead: a lead that ends for any reason but your Stop is on the waiting alert, and the board says "no
lead: press Launch".

**One new required host key**, in the gitignored `config/busyyaks.yml` (the launcher and every service refuse to
start without it):

```yaml
launch:
  # each agent session in its own systemd user scope, or null when the host runs no systemd user manager
  scopes: { lead_oomd: avoid, session_memory_max: null }   # session_memory_max: e.g. 16G for every non-lead session
```

`lead_oomd: avoid` MARKS a lead's scope `ManagedOOMPreference=avoid` (its cgroup gets `user.oomd_avoid=1`); per
systemd.resource-control(5) systemd-oomd then prefers other candidates. Not verified under real memory pressure.

**Order** (each step checked before the next):

1. Back up the database (§ The database).
2. Add `launch.scopes` to `config/busyyaks.yml`, and delete `lead_key_env` from `config/kanban.yml` if an earlier
   build of this change put it there (the engine refuses unknown keys: boot fails naming it).
3. `docker build -t busyyaks:local .`, then **restart the launcher** (`deploy/install-launcher.sh`). The new
   launcher keeps a lead's key in `LAUNCHER_STATE_DIR/leads.json` (0600, launcher-only). A lead started by the OLD
   launcher is not in that record and cannot `kanban_spawn`: stop it and Launch it again after step 5.
4. **Migrate**: `bin/web` runs `20261207463000` on start (engine Schema v12: `agent_sessions.lead_id`, `needs_lead`,
   `lead_key_digest` and `CHECK (needs_lead = 0 OR lead_id IS NOT NULL)`), and writes the current agent settings as
   a NEW revision in the lead-first shape: `spawns_for` / `spawn_launcher` / `launcher_follows` removed, the lead takes
   the work column types `spawns_for` named, each follower / spawner runs `under` the lead, a plain type (no prompt,
   takes nothing) becomes `standalone`. A revision it cannot convert (no lead to name, or a prompted type under none)
   stops the migration with the reason: fix it on Settings → Agents & launchers on the old version, then deploy again.
   The old revision stays in the history.
5. `docker compose up -d --no-build web mcp scanner github notifier`, `/up` 200, MCP `tools/list` lists
   `kanban_spawn`, then Launch each board's lead.

Rollback (`20261207463000` down): refused while a session under a lead is open, or while a revision saved on top of
the migration's uses `under` / `standalone` (import a pre-463 revision with `bin/agent-settings import` first: that one
stays the newest). With no later revision it writes the one from before the migration as the newest again; then it
drops the three columns.

## Sub-boards: the required `sub_boards` key

`config/kanban.yml` has the required key `sub_boards` (the sub-board's separator, its board template and workflow). **Upgrading:**
copy the `sub_boards:` block from `config/kanban.example.yml` into your `config/kanban.yml` (or set `sub_boards: null` for no
sub-boards); without the key the services refuse to boot (`unknown` / missing key, naming it) and the launcher must be
restarted (`deploy/install-launcher.sh`) to read it. To let a project's cards be split, add a column of type `split` to its
board in the board editor (after In progress, no agent transition in or out). The migration `20261231830000` adds
`cards.split_from` and `boards.branch`; its `down` drops them. A repo whose directory name holds the separator (`~`) is refused by
the scanner (a recorded scan failure naming it, on every scan, with its row left as it was): an already-enrolled repo whose directory name
holds `~` therefore STOPS being scanned on upgrade until its directory is renamed (`bin/rename-project <old> <new>` moves its rows and its
sub-boards; it refuses a new slug with the separator).

## Skins and Appearance (card 752)

- `./custom/` (git-ignored, yours) holds a deployment's own additions; compose mounts it read-only into `web` alone as
  `/custom` and never creates it (`create_host_path: false`: Docker would make it root's) — `bin/setup check` does, and
  `bin/setup secrets` (what `yaks update` runs). The two dirs read there are fixed in compose, like `ATTACHMENTS_DIR`:
  `SKINS_LOCAL_DIR=/custom/skins`, `CUSTOM_STYLES_DIR=/custom/styles`; either may be absent.
- Skins = `skins/` of the checkout (updated with it) + the deployment's own in `./custom/skins/`. Format:
  [`skins/README.md`](../skins/README.md). Files are re-read when they change: a new skin needs no restart; a broken one
  keeps the last good skins and shows the reason on Settings → Appearance (at boot it stops the services).
- Your own CSS = `./custom/styles/*.css`, by name, in a `<style>` at the end of every page's head (the sign-in page
  too), re-read when a file changes. Only regular `.css` files (no link), ≤ 256 KiB each, ≤ 512 KiB together, ≤ 32, UTF-8, without
  `</style`: a refused file keeps the last good CSS and is named on Settings → Appearance (at boot it stops web).
- Page layouts (the header's **Customize** switch: Today's widgets — order, full / half width, hidden) are the
  database's `layout_settings` (revisions, the newest is current), carried in every page's head:
  `docker compose exec -T web bin/layout-settings show | import < file.yml`. A stored layout that lacks a widget a newer
  version added shows it after the stored ones; one naming a widget the running version does not know is refused.
- Which skin shows, with the font / text size / density / wallpaper over it, is the database's `appearance_settings`
  (revisions, the newest is current): Settings → Appearance, the cog's Skin switch, or
  `docker compose exec -T web bin/appearance-settings show | import < file.yml`. Every browser and device shows it; a
  saved skin or wallpaper whose file is gone shows the dark base with a banner on every page naming it.
- The default is **Aurora** (its first wallpaper, nothing over it): a new deployment starts there, and a deployment
  whose Appearance nobody ever saved (only the first, `dark` revision) gets an Aurora revision from the migration
  (`20261231763000`). One where anyone saved a choice keeps it. Each browser's old choice (localStorage
  `busyyaks.skin`) is dropped — pick the skin once on Settings → Appearance.
- The density starts as **Comfortable** (every skin as it was): the migration (`20261232063000`) gives the newest
  saved Appearance a successor with `density: comfortable`. Compact is a choice on Settings → Appearance; a document
  for `bin/appearance-settings import` must name `density`.
- Upgrading from a checkout that kept its skins in `./data/skins/`: move them — `mkdir -p custom && mv data/skins
  custom/skins` — before the restart. Nothing is moved for you, and `./data/skins/` is no longer read: a saved skin
  left there shows the dark base and the banner naming it. `./custom` must exist before `docker compose up` (a missing
  one stops web with "bind source path does not exist"): `bin/setup check` or `yaks update` makes it.

## Install settings (every `.env` value)

**Settings → Install** shows every key of `.env` grouped (paths, network, performance, attachments, database,
reverse proxy, secrets) and changes it without an editor. The page never writes the file itself: bin/launcher, the
host process that owns the checkout, answers it (`install_settings` over its socket):

| step | what the launcher does |
|---|---|
| show | each key, its kind and value; a secret only as `set · 64 chars` (no character of it) |
| Check | every changed value against its kind (port, range, path, host, …) and the cross-checks (the two host ports differ, min ≤ max threads, `GIT_READ_MEMORY_BYTES` below `SERVICE_MEM_LIMIT`, `PUBLIC_HOST` needs an auth provider, `GITHUB_WEBHOOK_SECRET` set exactly when `github_hook` is on); `TZ` must be a zone the host's tz database has; a control character in any value is refused; a plan writes nothing; → the plan and its id |
| Apply | the same plan (an `.env` changed since → 409, check again): `.env` rewritten (0600, the old one kept as `env.bak-install-<stamp>` in `LAUNCHER_STATE_DIR`), `docker compose up -d --wait` for the six services, then the launcher restarts on the new file. Compose failing → the old `.env` back, compose again, the reason on the page |

- Secrets (`SESSION_SECRET`, the three `MCP_*` tokens, `GITHUB_WEBHOOK_SECRET`) are only **rotated**: the launcher
  generates the new value; it never appears in an answer, a record or a log. Rotating `SESSION_SECRET` signs everyone
  out; a rotated MCP token must be given again to whatever calls the MCP server with it (`yaks env`, the daily timer).
- Not changed here, each saying why: `PROJECTS_ROOT` (the Hello screen's Projects step, which moves the trusted
  repos), `LAUNCHER_STATE_DIR`, `HOST_UID` / `HOST_GID`, the container ports, `MCP_HOST`, the database keys
  (switching is a copy: § The database), and the host paths compose mounts or the launcher acts on
  (`LAUNCHER_RUN_DIR`, `GIT_EXCLUDES_FILE`, `CLAUDE_SESSIONS_DIR`: written by `bin/setup`; a browser choosing them could
  mount any file the user can read into the containers).
- Who can: every signed-in user of the dashboard (the auth provider's allowed users) — the same people who launch
  sessions. Rotating `MCP_BOARD_TOKEN` cuts off the sessions already running (restart them).
- The old `.env` (with the old secrets, after a Rotate) is removed once compose ran on the new one; it is kept in
  `LAUNCHER_STATE_DIR` only when the apply failed and was put back.
- Changing `WEB_HOST_PORT` moves the dashboard: the page names the new address. Behind the proxy, re-render it
  (`bin/render-deploy`) when `PROXY_UPSTREAM`, `PUBLIC_HOST`, the TLS paths or `ATTACHMENT_MAX_BYTES` change.

## Runtime settings (the services' timing)

How often each service works is a revision in the database, edited on **Settings → Runtime**
(`/settings/runtime`, the cog menu) or `docker compose exec -T web bin/runtime-settings show | import < file.yml |
import-env < .env`. Every service reads the current revision at its next turn: a save applies without a restart.

| key | was `.env` | read by |
|---|---|---|
| `scan_interval_seconds` | `SCAN_INTERVAL_SECONDS` | scanner (sleep), mcp (`last_scan` stale after 3 ×) |
| `writer_sync_seconds` | `WRITER_SYNC_SECONDS` | writer (sleep), web ("writer down" after 3 ×) |
| `github_interval_seconds` | `GITHUB_INTERVAL_SECONDS` | github (network, feed, merged PRs) |
| `github_ci_interval_seconds` | `GITHUB_CI_INTERVAL_SECONDS` | github (PR / CI polls), web + mcp + notifier (stale after 3 ×, window 10 ×), the webhook |
| `notifier_interval_seconds` | `NOTIFIER_INTERVAL_SECONDS` | notifier (ping delivery) |
| `notifier_watch_seconds` | `NOTIFIER_WATCH_SECONDS` | notifier (watch pass) |
| `watchdog_grace_seconds` | `WATCHDOG_GRACE_SECONDS` | notifier, web, mcp (launch / watchdog grace) |

- Each a whole number of seconds 1..86400; the watch pass (`notifier_watch_seconds` rounded up to whole `notifier_interval_seconds` turns) below 10 × `github_ci_interval_seconds`. A refused save is 422 with the reason; nothing is written.
- Revision 1 = `config/runtime.template.yml` (migration `20261217523000`), the values `.env.example` shipped.
- `writer_sync_seconds` came with the writer service: a database whose current revision lacks it (migrated before the
  writer) gets a new revision with it at the template's value (migration `20261219429000`); its `down` writes a
  revision without it.
- **Upgrading** (`bin/setup check` refuses a `.env` that still has one of the seven lines, so the import runs before it, on web alone — compose itself never runs the check):

  ```sh
  grep -E '^[[:space:]]*(export[[:space:]]+)?(SCAN_INTERVAL|WRITER_SYNC|GITHUB_INTERVAL|GITHUB_CI_INTERVAL|NOTIFIER_INTERVAL|NOTIFIER_WATCH|WATCHDOG_GRACE)_SECONDS=' .env > data/runtime-env.bak
  docker build -t busyyaks:local . && docker compose up -d --no-build --wait web    # migrates: revision 1 = the template
  grep -q 'WRITER_SYNC_SECONDS=' data/runtime-env.bak || echo WRITER_SYNC_SECONDS=30 >> data/runtime-env.bak  # a .env from before the writer has none
  docker compose exec -T web bin/runtime-settings import-env < data/runtime-env.bak  # revision 2 = your values
  sed -i -E '/^[[:space:]]*(export[[:space:]]+)?(SCAN_INTERVAL|WRITER_SYNC|GITHUB_INTERVAL|GITHUB_CI_INTERVAL|NOTIFIER_INTERVAL|NOTIFIER_WATCH|WATCHDOG_GRACE)_SECONDS=/d' .env
  bin/setup check && docker compose up -d --no-build mcp scanner github notifier writer
  ```

  Only web runs between the migration and the import (seconds), and the services that loop on these values start after it. Your values equal `config/runtime.template.yml` → the import adds an identical revision; skipping it is the same.
- Rollback: the previous release reads the six keys from `.env` again (it has no writer service) — put the lines back from `data/runtime-env.bak`.

## Skills (what a launched session is told)

busyyaks's board workflow is a set of skills, handed to each session busyyaks launches or spawns — **for that session
only**. Nothing is installed user-wide: a `claude` or `hermes` you start yourself on this host sees none of them.

### Agent rules: edit, commit, no install

| question | answer |
|---|---|
| Where do I edit them? | In the web. **Settings → Agent rules** (cog menu) = every file busyyaks's own sessions get, for all projects: the core skill, each agent type's file (Team lead `lead.md`, Worker, Sub team), the on-demand skills — `reviewer`, `qa`, `critic` (each with its "dispatched by" line) — and this deployment's layer (`skills.local_dir`). A project's page → **Settings** = EVERY file of that project's own `.busyyaks/skills/`: its `agents/<type>.md` (adds, or with `mode: replace` replaces — a switch on the card), its skills and their reference files, made and removed there too. One card per file; Write / Preview; Save. Or edit the same files in an editor — it is the same thing. |
| Where is a save written? | The **writer** service writes it (the only container with the projects read-write): busyyaks's files into this checkout (`skills/busyyaks/…`, the `skills.local_dir` layer), a project's into `<repo>/.busyyaks/skills/…`. It checks the file as a launch would read it (size within the type's launch budget, frontmatter, no `` !` `` line, no link) and refuses anything a launch would refuse, naming why. |
| Do I commit it? | Yes, like code: a save never commits. A changed busyyaks file is an uncommitted change in this checkout (the page lists it; `yaks update` refuses a dirty checkout until it is committed). A project's file is committed with that repo. |
| Does it need installing? | **No.** Nothing is installed anywhere — no Claude Code plugin, no `~/.claude` / `~/.hermes` / `~/.codex` entry. `bin/launcher` reads the files at **every launch** from the working tree, so a save reaches the **next** session started (committed or not); a session already running keeps the copy it started with. |
| How does a busyyaks session get them? | At each launch (web Launch, or the lead's `kanban_spawn`) the launcher selects the type's files in order — core → busyyaks's `agents/<type>.md` → this deployment's → the project's, by the override rule below — checks them, and copies them into the session's own stage `LAUNCHER_STATE_DIR/skills/<by_session>/` (0700, removed when the session ends). |
| Can a project change busyyaks's own rules? | Yes, for its own launches only (the override rule, `Skills.select` — one place, every view and save check calls it): its `agents/<type>.md` **adds** after the global ones, or **replaces** them when the file starts with `---` / `mode: replace` / `---` (then core + this file start the type); its `<name>/SKILL.md` with a global skill's name (`reviewer`, `qa`, `critic`, …) **replaces** that skill. The deployment's layer follows the same rule over busyyaks's. **Core is not replaceable** by a layer: it is the one place the board's rules reach a session (the MCP sends none) and every board's sessions share it — edit it for all on Settings → Agent rules. The project page shows per type which global file is added to and which replaced, and by which layer (the launcher's own composition). |
| How is it called? | **Claude Code**: `claude … --mcp-config <stage>/mcp.json --plugin-dir <stage> "/busyyaks:session <the type's prompt>" --remote-control <by_session>` — the stage is a plugin named `busyyaks`; the prompt's first word `/busyyaks:session` invokes the entry skill, which holds every selected file in order and lists the on-demand skills (`busyyaks:reviewer`, …). **Hermes**: `BUSYYAKS_SKILLS_DIR=<stage>` for that session only + `-s busyyaks-session-<token>`, and its per-launch overlay (`HERMES_MANAGED_DIR`) carries the board MCP. |
| How do we know it was used? | The launcher checks the started agent before keeping it: Claude Code's running process must carry `--plugin-dir <stage>` and `--mcp-config <stage>/mcp.json` on its argv; Hermes must list `busyyaks-session` (`hermes skills list` with this launch's environment). Otherwise the session is killed and the launch refused with the reason. The launch result and the launcher log name each file with its source and sha256. |
| And a session I start myself? | Gets none of it: no plugin dir, no board MCP, no busyyaks text — the files are only ever handed to a session busyyaks starts. |

No manifests — the shape of a layer is the rule. Every layer is a dir of the same shape:

| layer | where | committed in |
|---|---|---|
| busyyaks's own | `skills/busyyaks/` of this checkout | busyyaks |
| this deployment's | `config/busyyaks.yml` `skills.local_dir`, or `null` | this checkout |
| a project's | `<repo>/.busyyaks/skills/` | that repo — loaded only when `skills.project: allow` and the repo is trusted (row Folder trust); else the launch says `project_skills: left: <why>` and reads none of it; a leftover `.busyyaks/skills.yml` (the old manifest) leaves them too, named |

| in a layer | what | loads for |
|---|---|---|
| `core/SKILL.md` (+ reference `.md` files) | how a session works with the board and the kanban MCP. busyyaks's layer only, required; a `core/` in another layer is refused (not replaceable) | every session busyyaks starts |
| `agents/<type>.md` | what a session of that agent type does (`lead.md`, `worker.md`, `team.md` — the agent settings' type KEYS; another file name is refused). Optional frontmatter: exactly `mode: add` (the default, = none) or `mode: replace`; `mode: replace` in busyyaks's own layer is refused (nothing before it) | sessions of that type; each later layer's file is appended after the earlier ones (add), or stands in for all of them (replace) |
| `<name>/SKILL.md` (+ `.md` files) | an on-demand skill (`reviewer`, `qa`, `critic`, a deployment layer's own) | every session: listed in the entry skill by the name its CLI loads it with (hermes: `busyyaks-<name>-<token>`), loaded when the work needs it. A later layer's skill of the same name replaces it (the entry says `(project, replaces busyyaks's)`); `core`, `agents` or `session` is refused |

A skill = regular `.md` files, `SKILL.md` with frontmatter `name` (= its dir) + `description` (+ an optional one-line
`dispatch`: who dispatches it, when — shown on Settings → Agent rules; the staged copy carries name + description). The entry skill
`session` the session opens with = core, then `agents/<type>.md` of each layer, then the on-demand list; core's
reference files are staged beside it.

An `agents/<type>.md` names a type of the CURRENT agent settings: removing a type from Settings → Agents & launchers
while a layer still has its file refuses every launch with that file named — delete the file in the same change.

**Updates need no install**: `bin/launcher` reads the layers at every launch, so a change merged into this checkout
(or committed in a repo) reaches the next session started; a running session keeps the copy it started with (its sha
is in the launch result).

Per launch, `bin/launcher` selects the type's skills, validates them (a missing core, an `agents/` file for no agent
type, a stray file, a link, a size over `skills.max_bytes` / `max_start_bytes`, an agents file's frontmatter other than `mode` →
the launch is refused, nothing started), stages a copy in `LAUNCHER_STATE_DIR/skills/<session>/` (0700; removed once the session is gone) and hands it
to the CLI:

| kind | how | checked after the start |
|---|---|---|
| claude_code | `--mcp-config <stage>/mcp.json --plugin-dir <stage>` (plugin `busyyaks`; `--mcp-config` first — it takes several values, `--plugin-dir` ends them before the prompt) + the prompt opens with `/busyyaks:session` | the `claude` process's argv carries `--plugin-dir <stage>` and `--mcp-config <stage>/mcp.json` |
| hermes | `tmux new-session -e BUSYYAKS_SKILLS_DIR=<stage>` + `-s busyyaks-session`; the skills in `<stage>/busyyaks-skills/`, reached by the line `- ${BUSYYAKS_SKILLS_DIR}/busyyaks-skills` under `skills.external_dirs` of hermes's `config.yaml` | `hermes skills list`, run through the allowlisted command with this launch's environment (the running process is only read, to check it has that environment), lists `busyyaks-session`; else killed + refused with the file and the line to add |
| codex | an overlay `CODEX_HOME` = `<stage>/codex-home/`: each entry of your Codex home linked (auth, sessions, history — a session writes through the links), `config.toml` COPIED (Codex writes into it every run), its daemon dirs left for Codex to create; the skills in its `skills/` beside links to yours; `-c mcp_servers.busyyaks.url=… -c mcp_servers.busyyaks.bearer_token_env_var=BUSYYAKS_MCP_TOKEN`, the token read from `<stage>/codex/token` (0600) by the launch shell (`BUSYYAKS_MCP_TOKEN="$(cat …)" codex …`: on no argv); a repo busyyaks trusts gets `-c projects={"<dir>"={trust_level="trusted"}}` for this run, any other keeps Codex's folder prompt for you; the prompt opens with `$busyyaks-session-<token>` | the `codex` process runs with this `CODEX_HOME`, a non-empty `BUSYYAKS_MCP_TOKEN` and the `-c mcp_servers.busyyaks.url` flag (environment + argv read as data) |
| opencode | only in a repo busyyaks trusts (OpenCode loads a repo's own config and plugins with no prompt: any other is refused); `OPENCODE_CONFIG=<stage>/opencode/opencode.json` (0600, merged by OpenCode over yours): the type's model — `provider/id`, required — with `enabled_providers: [<provider>]` (a model OpenCode cannot resolve at the start would otherwise silently become its own free model: 3 of 20 starts, measured), `skills: [<stage>/skills]`, the MCP server with `Authorization: Bearer {file:<stage>/opencode/token>}`, and a start command whose template is the entry skill (refused when it, or the start prompt, holds what OpenCode expands: `$ARGUMENTS`, `` !`cmd` `` — a shell command it runs unasked —, `@path`, `{env:}`, `{file:}`); `--standalone` (without it OpenCode joins a shared background server started with ANOTHER session's config and token — measured); the prompt opens with that command | the `opencode` process runs with this `OPENCODE_CONFIG` and `--standalone` |
| pi | `--skill <stage>/skills -e <stage>/pi/busyyaks.ts` + `--approve` for a repo busyyaks trusts, `--no-approve` for any other (Pi's trust menu never blocks the start); the extension registers the MCP server for that process with the token read from `<stage>/pi/token` (0600); the prompt opens with `/skill:busyyaks-session-<token>` | the extension, when Pi loads it, writes `<stage>/pi/loaded.json` = its pid + argv (Pi overwrites its own `/proc` cmdline): that pid in the pane, `--skill <stage>/skills` in that argv |
| agy | an overlay `HOME` = `<stage>/agy-home/` (your home, `.gemini/` and `.gemini/config/` linked; `.gemini/config/mcp_config.json` merged 0600 with `busyyaks` so MCP connects before `-i` fires); skills under `<stage>/agy-skills/.agents/skills/` passed via `--add-dir`; `--no-server`; `--settings <stage>/agy/settings.json` (0600, merged read-only from your `settings.json`, never saved by agy: `queuedMessages: "queue"`, `sharedServer: "off"`, `agentViewOnStart: false`, `permissions.allow` + `mcp(busyyaks/*)`, `trustedWorkspaces` with the skills dir + the repo dir only when busyyaks trusts it); the prompt opens with `/busyyaks-session-<token>` | the `agy` process runs with this `HOME`, `--no-server`, `--add-dir <stage>/agy-skills` and `--settings <stage>/agy/settings.json` (environment + argv read as data) |

Hermes, measured on v0.21.5: an `external_dirs` entry passes `os.path.expandvars`, a relative one is anchored at
`HERMES_HOME`, a missing dir is skipped. So for every run busyyaks does not start (variable unset) the line stays
literal and points nowhere; set empty it is `/busyyaks-skills`, nothing either. (A bare `${BUSYYAKS_SKILLS_DIR}` line
would be `HERMES_HOME` itself when empty: do not use it.) `-s` naming a skill hermes cannot find makes it exit with
"Unknown skill(s)", which the start check reports as a failed start.

An agent that comes up without its stage (a launcher function that drops the flags) is killed and the launch refused.
No skill may be a symlink or pass through one (every path component under the checkout / the repo is checked, and
its real path stays inside), and no skill file may hold Claude Code's `` !`command` `` syntax (it runs the command
when the skill loads): refused with the file and line, never stripped. `skills.project: allow` still means a trusted
repo's committers write text the launched agent follows — the same trust its `.claude/` settings already have.
The launch result and the launcher log name each skill with its source, load and sha256.

### A Hermes session on the board

Every Hermes launch gets a per-launch overlay, `<stage>/hermes-managed/config.yaml` (dir 0700, file 0600, swept with the
stage), through `HERMES_MANAGED_DIR`. `~/.hermes/config.yaml` is read, never written.

| overlay key | value | why |
|---|---|---|
| `display.busy_input_mode` | `queue` | a ping typed mid-turn waits for the turn (Hermes's default cuts it) |
| `mcp_servers.busyyaks` | `.env` `MCP_HOST` · `MCP_HOST_PORT` · `MCP_BOARD_TOKEN` | the board token only in this file: never on argv, in tmux's command or a log |
| `tools.tool_search.enabled` | `false` | the MCP tools listed directly |
| `display.language` · `display.skin` | `en` · `default` | what the screen rules were captured on |
| `paste_collapse_char_threshold` | `1` | every paste is a one-line reference to its file, so a line left in the input is read back exactly |
| `onboarding.seen.busy_input_prompt` · `.tool_progress_prompt` | `true` | Hermes records a shown tip in the user's `config.yaml`: marked seen, a board session leaves that file byte-identical |

**One line in the operator's `config.yaml` is required:** `mcp_servers: {busyyaks: {enabled: false}}`, unless it already
lists a server (Hermes skips MCP discovery when the user's file has none). Inert: an ordinary session connects to nothing.

| after the start | not proven |
|---|---|
| the process runs with this launch's environment (read as data); then the **allowlisted** command (`launch.commands`, through the launch shell) answers `hermes config get` for each overlay key. Nothing from a pane's process is ever executed | session killed, launch refused naming the key or the line |
| pings | typed only into the process recorded in `LAUNCHER_STATE_DIR/hermes-board.json` (pid + start time). A Hermes started by hand: `unsupported`, named |
| a modal on screen (approval · clarify · sudo · secret · connection) | the ping waits and retries; the screen is read again right before Enter |
| the input decides every send, no memory (`capture-pane -e`: Hermes's hint is italic, typed text never; `paste_collapse_char_threshold: 1` makes every paste a `[Pasted text … → file]` compared byte for byte) | empty → paste, read back for about 1 s, Enter (never seen → the ping fails at once, `paste_unconfirmed`: a retry could paste it twice; a failed read-back or Enter after the paste → `unconfirmed`, never resent) · holds this ping (a dialog stopped its Enter, even across a collector restart) → Enter only (a failed Enter → `unconfirmed`, never resent: it may have landed). With no memory the screen cannot tell a line a failed ping left behind from one a dialog stopped: a `paste_unconfirmed` line that renders later stays in the input, and a later ping with the SAME text sends it with its Enter — so a ping reported failed can still be delivered, once · holds anything else → nothing typed, never glued or overwritten: the ping stays pending with the reason on its card and **fails visibly after the notifier's 30 min**, as does each later ping until the input is sent or cleared · unreadable → nothing typed, same path |
| who may be typed into | bin/collector reads the launcher's record itself; a request cannot claim it. An integrity guard between this host's own programs, not authentication: both sockets are this uid's |

Approval panel → card question, digits answer it. `clarify` is not relayed (a digit only locks a choice): the pane shows
blocked; a board session asks with `kanban_ask`. Phase: `tool` from its running-tool row, else "working" (its verb is
random). Adding Hermes to lead / worker / team is the operator's choice in Settings → Agents & launchers.

### Agent rules (busyyaks's own layers, every busyyaks session)

**Settings → Agent rules** (`/settings/agent-rules`) shows and edits every global markdown a session busyyaks launches
gets: one full-width card per file, grouped by who gets it — *every session* (`skills/busyyaks/core/SKILL.md` + its
refs), *per agent type* (`skills/busyyaks/agents/<type>.md`: the team lead, worker, sub team, plain — an empty card for
a type with no file yet), *on demand* (`reviewer`, …) and *this deployment* (`skills.local_dir`). Above them each type's
name, purpose (from its `under` / `takes` / `standalone`) and the files its entry skill holds in launch order, then
"+ this project's `.busyyaks/skills/agents/<type>.md`".

| | |
|---|---|
| Read | from `bin/launcher` (op `skills_layers` = `Skills.layers_answer`, the launch's own selection): the HOST checkout every launch reads, never the web image's copy. Launcher down or older → 503 "restart it" |
| Written | by the `writer` service, through its projects mount, into the ONE scanned repo whose `skills/` is this checkout's own (compose mounts `./skills` read-only into the writer at `/busyyaks/skills`; same device + inode) — never a path from the request, never a clone or fork of busyyaks. The checkout must be under `PROJECTS_ROOT` (else refused, saying how to fix it). The tree as it would be after the save is read the way a launch reads it (frontmatter, sizes, `max_start_bytes` per type, no `` !`cmd` ``, no symlink), and so is every scanned project's launch with it (a project's own `agents/<type>.md` adds to the entry skill: a save that would push one over is refused naming the project and type; one already over is not counted): any refusal → 422 verbatim, nothing written; a failure half way puts back the files already written. 409 = changed on disk. CRLF kept. A skill file cannot be removed; a blank `agents/<type>.md` removes it |
| Size | one number per card: what the file may hold so every launch still starts (`max_start_bytes` less the rest of the tightest type's entry skill; an on-demand skill: `max_bytes` less its other files); the breakdown is the tooltip |
| Git | tracked in the busyyaks repo; a save never commits. The page lists the uncommitted files: `yaks update` refuses the checkout until they are committed |

### Project rules (per project, per agent type)

A project's own rules for each agent type — "the lead of this repo plans in the card before coding", "workers here run
`make e2e` before a handoff" — are the project layer above: **`<repo>/.busyyaks/skills/agents/<type>.md`**. Write them in
the repo, or on the web: project page → **Settings** tab, one markdown editor per agent type of the current agent
settings — one full-width card per file, titled by the type's name (Team lead, Worker, …), each showing (folded) the
global layers it adds to, linked to Settings → Agent rules. There is no database copy: the file is the rule, and a hand
edit is what the page shows next.

| | |
|---|---|
| Read | by the web, from the repo (mounted read-only). A file reached through a symlink, over `skills.max_bytes` or not UTF-8 is shown as an error on its editor, never read |
| Written | only by the `writer` service (the one container with the repos mounted read-write), on Save: every key an agent type, each text UTF-8, not blank, within `skills.max_bytes`, no `` !`cmd` `` line, no symlink on the way — all checked, then each file replaced atomically (CRLF line endings kept). A blank editor removes its file |
| Launch budget | a launch's entry skill — busyyaks's core + its `agents/<type>.md` + the project's file — must fit `skills.max_start_bytes`. Each card shows ONE figure, what is left for its type ("n / m B", the breakdown in its tooltip), and a Save that would go over is refused naming the type and the most the file may hold; a file put there by hand over the budget shows as *launches refused* |
| Conflict | a file that changed, appeared or was removed on disk since the editor read it → 409, nothing written; **Load newest** reads the files again |
| Git | not ignored: commit `.busyyaks/skills/` with the repo (only `.busyyaks/workflow.yml` is kept out of git). busyyaks writes the file and never commits: each editor says what git holds of its file — *tracked by git · committed*, *Save leaves an uncommitted change* while you edit a committed file, *uncommitted change* after, *not in git yet* for a new one, *ignored by git* when the repo's ignore rules hide it. When the project is busyyaks's own checkout the tab adds that `yaks update` is refused while a tracked file here is uncommitted |
| Reaches a session | as every project skill does: `bin/launcher` reads the files at each launch and stages the type's file as an "Agent type" part of the entry skill `session` — **only when `skills.project: allow` and the repo is trusted** (`launch.trusted_paths`, or made by the launcher). The tab shows what a launch does with them, asked of the launcher itself: *read at launch* · *left out of launches* + why · *launches refused* + why (an invalid layer) · *unknown* (the launcher did not answer) |
| Never | read by a `claude` / `hermes` / `codex` you start from a terminal in the directory: none of them loads `.busyyaks/` (they read `CLAUDE.md`, `.claude/`, `AGENTS.md`, their own dot dirs), nothing is installed user-wide, and no MCP tool returns the files |

Every harness busyyaks can launch gets them the same way, because they are part of the skill, not of a CLI: Claude Code
through `--plugin-dir`, Hermes through `BUSYYAKS_SKILLS_DIR`. Codex is detected but not launchable yet
(`config/harnesses.yml` `kind: null`): once the engine has a launch kind for it and `lib/busyyaks/skills.rb` a
`Delivery` class for that kind (where the stage goes and how the entry skill is named and invoked), a Codex session's
entry skill carries the rules with no change to them.

API: `GET /api/projects/<slug>/agent-rules` → `{project, dir, path, types, files, errors, max_bytes, launches}`;
`global` (Settings → Agent rules' view, per type in launch order) + `global_error`; `POST` the same path with
`{files: {<type>: {base, body}}}` (`base` = the sha the editor loaded, `null` when there was
no file; `body: null` removes the file).

Setup: add `skills:` to `config/busyyaks.yml` (example in `config/busyyaks.example.yml`), and for hermes launchers the
line `- ${BUSYYAKS_SKILLS_DIR}/busyyaks-skills` under `skills.external_dirs` of the `config.yaml` hermes reads; restart
the launcher.

## The writer service and `.busyyaks/workflow.yml`

Card #429: each project's board shape (columns + workflow) lives in its repo at `.busyyaks/workflow.yml`, kept out of
git. The `writer` compose service is the only one that mounts `PROJECTS_ROOT` read-write; it writes that file (and
`/.busyyaks/workflow.yml` in the repo's `.git/info/exclude`; card #477: only the file — an older `/.busyyaks/` line is
replaced, so the repo can commit its `.busyyaks/skills`) and nothing else.

| | |
|---|---|
| Settings → Runtime | `writer_sync_seconds` (30 as shipped): a hand edit is applied within it; the board header says "writer down" after 3 periods without a look |
| socket | `/data/run/writer.sock` (0600, created by the writer): the web's workflow editor saves through it; writer down → Save / Reset answer 503, nothing saved |
| first start | every project without a file gets its current board written; `docker compose logs writer` → `writer: sync exported=N` |
| refused file | `workflow_files.error`, shown above the board; the board keeps the shape last applied until the file is fixed |
| never | a committed `.busyyaks/workflow.yml` (refused: `git rm --cached` it), a `.gitignore` `!` rule that re-includes it (refused) |

## Folder trust (the launcher)

The launcher answers Claude Code's "Yes, I trust this folder" prompt, which lets the repo's `.claude` settings, hooks
and `.mcp.json` run, only for a repo trusted from outside the repo:

| | |
|---|---|
| `config/busyyaks.yml` `launch.trusted_paths` | repo roots you list (a `.git` in each): container paths under `PROJECTS_MOUNT`, each exactly that dir, never what lies under it. Required (`[]` for none); the launcher refuses to start on one that is not a repo root or resolves outside `PROJECTS_ROOT`. One that does not exist (a repo moved or deleted) is not trusted and named in the launcher's log and in a launch's refusal; the launcher still starts and serves the others. Read at launcher start: after an edit, `deploy/install-launcher.sh` |
| made by the launcher | a "new repo" (`git init`) only — **never a clone**, an `owner_remotes` URL or a fork under your own name included: what a URL serves is whoever owns it. At the init the launcher writes a random nonce (32 bytes, hex) to the repo's `.git/busyyaks-created` (0600) and records it in `.env` `LAUNCHER_STATE_DIR/created.json`; the repo is trusted while that file holds the recorded nonce. A repo removed and made again at the path has no nonce (or another): not trusted, its entry dropped. `LAUNCHER_STATE_DIR` is the launcher's own: 0700, outside every container mount. A record it cannot read refuses the launch before a session starts |
| anything else | the prompt stays on screen (`trust: left`), every clone included: the launch flash says so, and a card the session owns gets it as a session dialog. Spawned workers stop on it too, for every repo not listed |

The clone: the URL is parsed strictly (`https://<host>/<owner>/<repo>[.git]` or `git@<host>:<owner>/<repo>[.git]`, plain
names only, no `.`/`..`, userinfo, port, query, fragment or `%`) and git gets only the URL rebuilt from those parts;
https / ssh only (`protocol.allow=never` otherwise), no hook, no submodule, no LFS download, and an environment of
only `PATH`, an empty `HOME`, `SSH_AUTH_SOCK` / `LANG` when set, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`,
an empty `GIT_TEMPLATE_DIR` and `GIT_LFS_SKIP_SMUDGE=1` (nothing else of the launcher's environment) — so an `insteadOf`
or a `protocol.<x>.allow` in your own gitconfig or environment cannot change where it reads from. **ssh is the supported
route for a private repo** (it still finds your keys); an https clone that needs a credential helper does not
authenticate.

**Claude Code's own trust list.** Claude Code remembers an answered prompt per path in `~/.claude.json`: a path once
trusted (by you, or by the launcher) stays trusted for Claude Code whatever busyyaks later decides. busyyaks never reads
or writes that file. Revoking a path = removing its entry there. A repo removed and made again at a trusted path is
trusted by Claude Code again; doing that needs write access under `PROJECTS_ROOT`, which already allows planting hooks
in any repo, so it is not a new capability — but it is not something busyyaks can close.

Upgrading: `launch:` and `LAUNCHER_STATE_DIR` are part of the one upgrade list in § The host launcher (keys first, then
the launcher, then build / up). Repos you launch that are not listed now stop on the prompt, spawned workers included, until you answer it once.

## Sandbox (`launch.sandbox`: each session in its own coi container)

`launch.sandbox: null` runs a session on this host as your user: the agent has your SSH keys, tokens, `.env` files and
the host's Docker socket (root on the host). `launch.sandbox: {kind: coi, …}` runs each session in its own
[coi](https://github.com/coipond/coi) system container on Incus instead: root, systemd and its own Docker inside, none
of your credentials or environment, egress and monitoring as the coi profile says. The key is required; a deployment
from before it adds `sandbox: null` under `launch:`.

**coi is the default**: `config/busyyaks.example.yml` ships `{kind: coi, …, incus_project: default, profile:
busyyaks}`, and `install.sh` runs `yaks sandbox setup` before the stack starts; `install.sh --no-sandbox` /
`bin/setup --no-sandbox` write `sandbox: null` into the config they copy instead (an existing config is never changed:
one that sets the sandbox is refused — turning it off is your edit). An existing config keeps what it says.

**`yaks sandbox setup`** (`cli/yaks/sandbox.rb`; `yaks sandbox check` = the checks only): reads `launch.sandbox`
(`null` → says what a session reaches, nothing to do), runs the checks below, takes the first that fails, runs its one
fix, checks again — each fix at most once; one that did not take stops it with the check's reason and fix (exit 1).
Before any check runs, `setup` and `check` hash the `coi` the config names: one that is not the pinned release is never
run (remove it; `setup` then installs the pinned one). The checks run with only `PATH` and `HOME`, as the launcher's do.
`install.sh` runs it on `/dev/tty` (under `curl … | sh` its own stdin is the script), or on `/dev/null` with no
terminal: a ready host passes, a step that asks stops.

| failing | fix it runs |
|---|---|
| coi | the release `deploy/coi/pin` names: its binary downloaded and refused unless its sha256 is the pinned one (coi's installer downloads it again unchecked and installs it with sudo and a capability — so it is checked before the installer runs); coi's `install.sh` at that tag, refused unless its sha256 is pinned, run in this terminal with `VERSION=<tag> INSTALL_DIR=/usr/local/bin` (it asks for **sudo**: Incus, nftables, the `incus-admin` group, its sudoers rule; and which build — take the pre-built binary); then `/usr/local/bin/coi` refused unless its sha256 is the release's and it is the `coi` the config names. No terminal → refused (it asks questions) |
| Incus | none: what coi's installer leaves undone is yours (the check's fix) |
| incus-admin | none: in the group but not in this login → "log out and in"; not in it → the `usermod` line |
| Incus project | `incus project create <p> -c features.images=false -c features.profiles=false` |
| profile | Install profile (below); a profile there that fails validation → stops with coi's errors |
| base image | `coi build` |
| coi health | `coi health --fix --profile <p>` (on a terminal: its fixes may ask for sudo) |

A new pin = a newer coi release read through (its `install.sh` too) and all four lines of `deploy/coi/pin` changed
together, from the release's `checksums.txt`.

**From the web** (`/hello`'s Sandbox step, or Settings → Agents & launchers): give the Incus project and the profile name (`coi` and `incus` are the programs
on the launcher's PATH — the web never names a program it runs; another path is a host edit), **Check**,
**Install profile** if it is missing, **Enable**. bin/launcher runs every step on the host (the web only relays,
`GET/POST /api/settings/sandbox`):

| check | passes when | fix shown when it fails |
|---|---|---|
| coi | `<coi> version` prints a version | coi's installer |
| Incus | `<incus> version` reaches the server | the daemon's status; the group |
| incus-admin group | `id -Gn` of the launcher process lists `incus-admin` | `sudo usermod -aG incus-admin <user>`, log out and in, restart the launcher |
| Incus project | `incus project show <project>` | `incus project create <project> -c features.images=false -c features.profiles=false` |
| base image | the profile's `[container] image` (`coi profile info`) is in that project | `coi build` |
| profile | `~/.coi/profiles/<profile>/config.toml` exists and `coi validate profile <file>` passes | Install profile (copies `deploy/coi/profile.example.toml`, never over a different file) |
| coi health | `coi health --profile <profile>` exits 0, or 1 (degraded: its warnings shown) | `coi health --fix --dry-run`; each failed check's own message (e.g. `nft not installed — sudo apt install nftables`) |

A check that cannot run is a failure with its reason. **Enable** runs every check again, refuses unless all pass and
the results are the ones shown (else: check again), then rewrites the one `sandbox: null`
line under `launch:` in place (backup `LAUNCHER_STATE_DIR/busyyaks.yml.bak-sandbox-<UTC>`), records it in
`LAUNCHER_STATE_DIR/sandbox-setup.json` and exits; systemd starts the launcher on the new config. Sessions already
running stay where they started. Before enabling, the panel lists each configured launcher coi refuses and the agent
types that use it.

**Off is host-only**: set `sandbox: null` again and restart the launcher. Turning it off hands sessions your keys and
the Docker socket again — the web may narrow what an agent reaches, never widen it, so it has no Disable button.

By hand — host setup (once, needs sudo — coi's own installer does it: Incus, the `incus-admin` group, nftables and its
sudoers rule; `yaks sandbox setup` does all of this, checked):

```bash
curl -fsSLO https://raw.githubusercontent.com/coipond/coi/v0.18.0/install.sh   # the pinned tag (deploy/coi/pin)
sha256sum install.sh                         # = COI_INSTALLER_SHA256 in deploy/coi/pin; read it, then:
VERSION=v0.18.0 bash install.sh
coi build                                    # the base image (~5-10 min)
mkdir -p ~/.coi/profiles/busyyaks && cp deploy/coi/profile.example.toml ~/.coi/profiles/busyyaks/config.toml
coi validate profile busyyaks && coi health
```

Then in `config/busyyaks.yml`:

```yaml
launch:
  sandbox: { kind: coi, coi: coi, incus: incus, incus_project: default, profile: busyyaks }
```

and restart the launcher (`deploy/install-launcher.sh`).

What a launch does then (`lib/busyyaks/sandbox.rb`):

| step | where | what |
|---|---|---|
| stage | bin/launcher | `<stage>/coi.toml` (the session's coi config layer: its name, the Incus project, the repo at its host path, the stage read-only, Claude Code's credentials) and `<stage>/sandbox.json` (the plan), 0600 |
| holder | bin/sandbox-run (the pane) | `coi run --profile <p> --workspace <repo> --slot 1 -- sleep infinity`: coi's full sandbox for the session's life, its own process group |
| MCP | bin/sandbox-run | an Incus proxy device: the box's `127.0.0.1:MCP_HOST_PORT` connects to the host's, so the stage's `mcp.json` works unchanged and the MCP server stays on loopback |
| agent | bin/sandbox-run | `coi container exec -t <ctr> --user 1000 --cwd <repo> -- <agent argv>` on the pane's terminal |
| end | bin/sandbox-run | the agent exits or the pane is killed → the holder gets SIGTERM, coi deletes the box |
| sweep | bin/launcher | a busyyaks container (`by-…`) whose session is gone is `coi kill`ed (a sandbox-run killed outright); coi runs with the launcher's own layer `<LAUNCHER_STATE_DIR>/coi-sweep.toml` (the `incus_project`) |

The launcher's start checks and the collector find the agent in its box through the pane's `incus exec` and the
container's cgroup (`lib/busyyaks/proc_tree.rb`): the box's processes are in the host's `/proc`.

Refused under coi (at launch, nothing started — never run on the host instead): a launcher of any kind but
`claude_code` (Hermes, Pi, OpenCode, Codex and Antigravity CLI prove their start from the agent's environment or a file it writes on
the host), a `via_shell` launcher (a function of the host's shell profile), and a launch that hands the agent an
environment.

**How a boxed session talks to busyyaks and the other agents** (measured on a real coi v0.18.0 box by
`scripts/ci/sandbox-e2e <incus-project> [--open-network]`, no LLM: a fake agent, a fake board MCP; in CI by
`test/integration/sandbox_run_test.rb` and `launcher_sandbox_test.rb`):

| channel | in a box |
|---|---|
| board MCP (`kanban_*`) | works: `--mcp-config` in the read-only stage (readable as the box's `code` user), the proxy device maps the host's loopback port, the session's bearer |
| card comments, answers, dialogs typed into the session | works: the pane's terminal is the box's (`coi container exec -t`) |
| skills (`--plugin-dir`) | works: the stage, read-only |
| identity (tmux session, agent name) | from the launch prompt (`{session}`, `{agent}`); `$TMUX` is not in the box |
| `kanban_claim` / `register` / `spawn` / `assign_worker` | works: the launcher checks the named session on the host's tmux |
| the agents sidebar, start checks | works: ProcTree follows the pane's `incus exec` into the box; the agent's repo = that exec's `--cwd` (its own cwd link is another user namespace's, unreadable on the host); an exec carrying claude's argv is never taken for claude |
| subagents (`SendMessage` within the session) | works: in the session's own process |
| `SendMessage` between separate sessions, Remote Control's session link | no: each box has its own `~/.claude` (busyyaks coordinates agents through the board) |
| git | the repo and a worktree of it (coi mounts the common git dir); nothing else of the host |

Not carried into a box yet: Claude Code's per-process status record (`CLAUDE_SESSIONS_DIR`: the agents sidebar shows
the session with its status unknown, saying why) and its transcripts (comment metrics read none for a boxed session).
`git push` from the box: busyyaks hands none by default — with coi the default, a fresh install's sessions cannot push
or open a PR until one is configured (the documented cost of the default). Two ways to grant it — `github_bots` (§ GitHub bots: a 1-hour
token for one repo, minted per session, into that session's box only), or a credential in the coi profile
(`[[credentials]]`, commented at the end of `deploy/coi/profile.example.toml`; or `forward_env`): it reaches EVERY boxed
session on every repo, so make it a fine-grained token limited to the repos you name — never your host's `gh` login.

## The database

`.env` `DATABASE_ADAPTER` (required, no default; `.env.example`: `sqlite`) — `lib/busyyaks/database.rb`. Five processes
(web, mcp, scanner, github, notifier) write it; on both adapters write transactions run one at a time. Switching
adapters starts on an empty database, unless the data is copied (SQLite → PostgreSQL: the runbook below).

### SQLite (`DATABASE_ADAPTER=sqlite`)

`data/busyyaks.sqlite3` is written by five processes (web, mcp, scanner, github, notifier). Every connection
(`config/providers/db.rb`, `lib/busyyaks/sqlite.rb`) runs it in **WAL** journal mode, waits up to
`SQLITE_BUSY_TIMEOUT_MS` (`.env`, required) for another process's write lock, and opens every transaction with
`BEGIN IMMEDIATE` (the write lock up front, so a read-then-write never fails with "database is locked").

- `data/` must be a local file system (ext4, xfs, …). WAL shares memory between the processes through
  `busyyaks.sqlite3-shm`; a network file system (NFS, SMB) cannot do that. A connection that does not get WAL fails the
  boot.
- The database is three files while it runs: `busyyaks.sqlite3`, `-wal`, `-shm`. A plain file copy of
  `busyyaks.sqlite3` is a backup only with the five services stopped. A running database is backed up with
  `VACUUM INTO` (a consistent snapshot under WAL):
  `mkdir -p data/backups && docker compose exec -T web sqlite3 /data/busyyaks.sqlite3 "VACUUM INTO '/data/backups/busyyaks-$(date +%F-%H%M).sqlite3'"`.
- An existing database in the old `delete` journal mode switches on the first connection that gets it alone. While
  another process holds it, `PRAGMA journal_mode = WAL` waits `SQLITE_BUSY_TIMEOUT_MS`, then the boot fails with
  "database is locked" (the service restarts; nothing runs on the old journal). Switch it once, explicitly: stop the
  five services, back up the file, run
  `docker compose run --rm --no-deps web sqlite3 /data/busyyaks.sqlite3 "PRAGMA journal_mode = WAL"` (prints `wal`;
  the mode is kept in the file), then start them.
- Run those `sqlite3` commands as the services' user (compose `user:` = `HOST_UID:HOST_GID`, as above), never
  `--user root`: SQLite creates `-wal` / `-shm` next to the database, and root-owned ones would lock the services out
  (`bin/entrypoint` refuses to start on files in `data/` it does not own).

### PostgreSQL (`DATABASE_ADAPTER=postgresql`)

Sequel's `postgres` adapter (the `pg` gem, precompiled with its libpq). `.env`: `POSTGRES_HOST` (a host name, an
address, or a Unix socket directory), `POSTGRES_PORT`, `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_LOCK_TIMEOUT_MS` — all
required; the password is passed as a connect option, never in a URL. The role must own the database (the migrations
create its tables when `web` starts: `bin/web` runs `hanami db migrate --no-dump`; run it by hand the same way —
`--no-dump`, as the dump would overwrite the committed SQLite `config/db/structure.sql`, and the image has no
`pg_dump`). Every transaction first sets `lock_timeout` = `POSTGRES_LOCK_TIMEOUT_MS`, then takes one advisory lock
(`pg_advisory_xact_lock`, `lib/busyyaks/postgres.rb`), so read-then-write transactions run one at a time as on SQLite,
and a writer behind a held lock fails after the bound ("canceling statement due to lock timeout") instead of waiting
forever.

- Your own server: point the keys at it. The services run on Docker's default bridge (`network_mode: bridge`), so a
  server on the host must listen on an address the containers reach.
- The compose `postgres` service: `.env` `COMPOSE_PROFILES=postgres` (every `docker compose up` starts it, and the app
  services wait until it is healthy), `POSTGRES_HOST=/data/postgres-run`, `POSTGRES_PORT=5432`, a DB / USER / PASSWORD
  of your choice (the image creates them on its first start). It runs as `HOST_UID:HOST_GID`; its cluster is
  `data/postgres/<major>/docker` (PostgreSQL 19: `data/postgres/19/docker`), its socket `data/postgres-run` — create
  `data/postgres` and `data/postgres-run` as that user before the first start
  (`mkdir -p data/postgres data/postgres-run`). It has no network: the app services reach the socket through their
  `data/` mount, and every login needs the password (`--auth-local=scram-sha-256`).
- Back up (the password and names are the service's own environment, expanded inside the container — never on the
  host's command line; the dump is readable by you alone): `umask 077; mkdir -p data/backups && docker compose exec -T postgres sh -c 'PGPASSWORD="$POSTGRES_PASSWORD" exec pg_dump -h /var/run/postgresql -U "$POSTGRES_USER" -Fc "$POSTGRES_DB"' > "data/backups/busyyaks-$(date +%F-%H%M).pgdump"`
  (restore into an empty database with `pg_restore`).

### Upgrading PostgreSQL (the compose `postgres` service, a new major version)

A new major version of PostgreSQL cannot open the old one's cluster. The compose service moved from 16 to **19**;
a later major will be the same steps. Data moves by dump and restore into a new, empty cluster; the
old cluster stays on disk untouched, which is the rollback. The 19 service refuses to start while a cluster of the old
layout (PostgreSQL 17 and older: `PG_VERSION` directly in `data/postgres`) is there, and names this section — it never
creates an empty cluster beside it.

Run 1–3 **before** updating the checkout (the running PostgreSQL 16 makes the dump):

1. Stop the six services: `docker compose stop web mcp scanner github notifier writer`.
2. Dump (the password and names are the service's own environment, expanded inside the container — never on the
   host's command line; the dump is readable by you alone): `umask 077; mkdir -p data/backups && docker compose exec -T postgres sh -c 'PGPASSWORD="$POSTGRES_PASSWORD" exec pg_dump -h /var/run/postgresql -U "$POSTGRES_USER" -Fc "$POSTGRES_DB"' > "data/backups/busyyaks-pre-pg19-$(date +%F-%H%M).pgdump"`
   — check it is not empty (`ls -l data/backups`).
3. Stop PostgreSQL and set the old cluster aside: `docker compose stop postgres && mv data/postgres data/postgres-16 && mkdir data/postgres`.
4. Update the checkout (`yaks update`, or `git pull`), build: `docker build -t busyyaks:local .`.
5. Start PostgreSQL 19 alone (it creates the empty cluster with `.env`'s DB / USER / PASSWORD):
   `docker compose up -d --wait postgres`.
6. Restore: `docker compose exec -T postgres sh -c 'PGPASSWORD="$POSTGRES_PASSWORD" exec pg_restore -h /var/run/postgresql -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --exit-on-error' < data/backups/busyyaks-pre-pg19-<stamp>.pgdump`
   — no output and exit 0. If it stops with an error, the new cluster holds a partial copy: `docker compose stop
   postgres && mv data/postgres data/postgres-19-failed && mkdir data/postgres`, fix the cause, and run 5–6 again
   (the dump and `data/postgres-16` are untouched).
7. Start: `docker compose up -d --no-build web mcp scanner github notifier writer`; check `/up` 200, the board's
   cards, a new card gets the next id, MCP `tools/list`.
8. Rollback: `docker compose stop`, `mv data/postgres data/postgres-19 && mv data/postgres-16 data/postgres`, check out
   the previous release (its compose file runs PostgreSQL 16 on the old layout), build, `docker compose up -d`.
   Once 19 has run for a while, `data/postgres-16` can go.

Your own server: upgrade it your way (`pg_upgrade`, or dump and restore); busyyaks needs nothing from a particular
version beyond what the test suite runs on (`postgres:19.0-alpine`).

### Switching SQLite → PostgreSQL (one time, the data moves)

`bin/db-copy-sqlite-to-postgres` (`lib/busyyaks/db_copy.rb`): refuses a target database that has any table, migrates
it with the app's migrations, refuses a SQLite file at another schema version, copies every table in foreign-key order
with its ids in one transaction, moves every id sequence past the copied ids, then verifies every table (row count +
SHA-256 over all rows) and fails on any difference. The SQLite file is opened read-only: it stays as it was, which is
the rollback. Attachments are files (`ATTACHMENTS_DIR`) and do not move. CI runs it on a fixture with rows in every
table (`test/unit/db_copy_test.rb`).

1. Stop the six services: `docker compose stop web mcp scanner github notifier writer`.
2. Back up the SQLite file: `mkdir -p data/backups && docker compose run --rm --no-deps web sqlite3 /data/busyyaks.sqlite3 "VACUUM INTO '/data/backups/busyyaks-pre-postgres-$(date +%F-%H%M).sqlite3'"`.
3. `.env`: `COMPOSE_PROFILES=postgres`, `DATABASE_ADAPTER=postgresql`, `POSTGRES_HOST=/data/postgres-run`,
   `POSTGRES_PORT=5432`, `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD` (`openssl rand -hex 32`),
   `POSTGRES_LOCK_TIMEOUT_MS=15000`. Keep `SQLITE_BUSY_TIMEOUT_MS` (the rollback uses it).
4. Build, create the dirs, start PostgreSQL alone: `docker build -t busyyaks:local . && mkdir -p data/postgres data/postgres-run && docker compose up -d --wait postgres`.
5. Copy + verify: `docker compose run --rm --no-deps web bin/db-copy-sqlite-to-postgres --from /data/busyyaks.sqlite3`
   — one `copied` and one `verified … rows  sha256 …` line per table, then `done: N tables, M rows copied and
   verified`. Any refusal or difference exits non-zero, nothing committed: the target is untouched (a non-empty
   target, a missing file), or migrated with only the migrations' own rows (a schema-version refusal, a value that does not fit its column, a difference).
   The copy only runs into a database without tables: fix, then drop and recreate the target database (or stop
   postgres and empty `data/postgres`) before running it again.
6. Start: `docker compose up -d --no-build web mcp scanner github notifier writer`. mcp, scanner, github, notifier and writer wait for web to be healthy
   (it migrates first). If web is not healthy within its `start_period` (120 s) and 3 more checks — a long
   migration —, `up` exits `dependency failed to start` and leaves those five Created, not started (a restart policy
   never starts a container that never ran): once `/up` answers, run the same `up` again.
7. Check: `/up` 200; the board shows the cards; MCP `tools/list`; a new card gets the next id;
   `docker compose logs --since 5m web mcp scanner github notifier writer | grep -i error` empty.
8. Rollback: `.env` `DATABASE_ADAPTER=sqlite` (and `COMPOSE_PROFILES=` empty), `docker compose up -d --no-build web
   mcp scanner github notifier`: the services open the untouched SQLite file. Writes made on PostgreSQL in between
   are not in it.

## Dictation (the card dialog's mic)

An open card's comment box has a mic button; **⌥R / Alt+R** held anywhere in the card records (push-to-talk: release it to stop) (each viewer picks
another key, or none, on **Settings → Shortcuts**: kept in that browser; combos the browser, the OS or the editor owns are
refused with the reason; a combo another app on the computer takes never reaches the browser — the recorder shows
the modifiers but never the key, and says so). You speak, the words
appear in the comment while you talk (2.5 s windows, the words two passes agree on are kept, the rest shown as it
settles), and Save posts it like a typed comment. The text is read-only while it records; a failed window shows the
server's reason under the box and is retried. Off by default (no Settings → Dictation revision: no mic anywhere).

```
browser (16 kHz mono WAV windows) ── POST /api/dictation (session + CSRF) ──▶ web ── multipart ──▶ speech server
                                                                     Settings → Dictation's URL /v1/audio/transcriptions
```

The speech server is any **OpenAI-compatible** `POST /v1/audio/transcriptions` that answers `verbose_json` with word
timings (`words`, or `segments[].words`; both `timestamp_granularities[]=word` and `timestamp_granularities=word` are
sent): OpenAI itself, a faster-whisper server, a vLLM fleet's load balancer serving a whisper or parakeet model. Its
URL and token are Settings → Dictation's; the web calls it, the browser never does, and no answer carries the token.

| where | key | value |
|---|---|---|
| **Settings → Dictation** (`/settings/dictation`, the cog) | on / off · URL · token · model · timeout · longest | revisions in table `dictation_settings` (newest = current, every one kept; nothing seeded = off). **URL** = the server's base or full endpoint, http(s), no credentials / query / fragment; empty only while off. **Token** = its bearer, empty = none sent; write-only: the page shows only "saved · …abcd" (a long token's last 4), stored in the database in clear (every service reads that database: use a token for this server only; every revision is kept, so a replaced token stays readable in the older rows — revoke it on the server when you rotate); a changed URL needs its token typed again or **None** — the saved bearer is never sent to another URL. **Connect** = the typed server's `GET /v1/models`, nothing saved. The model is picked from that list; an enabled one the server does not list (or a server that cannot be read) is refused on Save; `timeout_seconds` 1..300, `max_seconds` 30..600 (30 = the mic's longest window); **Test** = 1 s of silence through the form's server + model, nothing saved; the next recording uses a save, no restart. Over `http://` the token travels in clear: https across a network, http only on loopback / a docker network |
| `.env` (optional) | `COMPOSE_FILE`, `DICTATION_NETWORK` | a server reachable only on a docker network (below) |

`bin/setup check` refuses an old `.env` `DICTATION_URL` / `DICTATION_TOKEN` line (type them on the page, then delete
both lines). `/api/dictation`: 404 off · 400 not that WAV ·
413 longer than `max_seconds` · 502 the server unreachable, timed out or erroring (its reason) · 503 misconfigured.
`GET/POST /api/settings/dictation` (`{base, doc}`, `doc.token` null = keep the saved one (same URL only): 409 stale
base, 422 refused) · `POST /api/settings/dictation/models` (`{url, token}` → `{models, models_error}`, 422 refused) ·
`POST /api/settings/dictation/test` (`{doc}` → `{text, words, ms}`, 422 refused, 502 the server's error). From a shell:
`docker compose exec -T web bin/dictation-settings show | import < file.yml`.

**Moving off `config/busyyaks.yml`** (card 634): the web boot refuses a `dictation` key there, naming the move.
Either type it on the page, or copy the block into a file and add `url` + `token` (the old `.env` `DICTATION_URL` /
`DICTATION_TOKEN`; `""` = none) (`{model, timeout_seconds, max_seconds, url, token}` = on; `none` = nothing to
import), delete the block from `config/busyyaks.yml` and both lines from `.env`, restart web, then
`docker compose exec -T web bin/dictation-settings import < file.yml` (checked like a Save: the model must be one the
server lists), and delete the file.

**No speech server yet?** Run one on the same host (CPU; a GPU image `0.8.3-cuda` exists), then download a model into it:

```sh
docker run -d --name speaches --restart unless-stopped -p 127.0.0.1:8000:8000 \
  -v speaches-cache:/home/ubuntu/.cache/huggingface ghcr.io/speaches-ai/speaches:0.8.3-cpu
curl -X POST http://127.0.0.1:8000/v1/models/Systran/faster-whisper-small     # once: fetches the model
```

The web container cannot reach the host's `127.0.0.1`; publish the server where the container sees it, or put both on
one docker network:

**A server on a docker network** (e.g. a fleet load balancer that serves inference only to containers on its client
network, never on a public address): `docker-compose.dictation-network.yml` moves the web service from the default
bridge onto that existing network, where the server answers by its container name. In `.env`:

```sh
COMPOSE_FILE=docker-compose.yml:docker-compose.dictation-network.yml
DICTATION_NETWORK=speech-clients              # docker network ls; must exist, not --internal
```

then `docker compose up -d --no-build web`, and on **Settings → Dictation**: URL `http://speaches:8000` (the server's
container name on that network), token None, Connect, Mic on, the model (e.g.
`Systran/faster-whisper-small`), timeout 30, longest 120, Test, Save. Check: open a card, press the mic (the browser asks for the microphone once:
https or localhost only), speak, stop — the words are in the box.

## Terminals (an agent's live screen)

**Open terminal** on the board's session strip and a card's **Terminals** section show an agent session's tmux pane
in the browser, live, at the pane's own size (the browser never resizes the agent's window). It opens **read-only**;
**Take control** lets your keys reach the agent until **Release control**. This reverses the launcher's earlier rule
that only a verdict about the screen leaves the host: the screen and your keys now cross the web.

| | |
|---|---|
| config | `config/busyyaks.yml` `terminal: { public_host: allow \| deny, max_open: 1..64 }`, required, no default. `public_host: deny` refuses a terminal opened through `PUBLIC_HOST` (modes 2 and 3); `127.0.0.1` / `localhost` on `WEB_HOST_PORT` (an `ssh -L` forward included) always may. `max_open` = terminals open at once in the web process (each holds one thread); one more → 503 |
| who | a signed-in session only (`Auth.identify`; with `provider: none` that is anyone who reaches the port, as for the rest of the dashboard); never the MCP bearer (the MCP server has no such route) |
| page | the upgrade must carry an `Origin` equal to its Host's own origin (no Origin, or another site's → 403): a page elsewhere cannot open one |
| which session | only a session busyyaks launched, with an open registration on a board → else 404; the launcher then attaches only a running session with an agent (claude, or a `launch.commands` command) in its pane → else 404 / 403 |
| keys | dropped unless in control, in the page, in the web relay and in the launcher (each refuses on its own). The viewer's tmux client is `read-only` for its whole life and never takes a key: in control a key is `tmux copy-mode -q ; send-keys -H <hex bytes>` into the session's pane in one tmux command — any mode of the pane (copy mode, choose-tree: their key tables take even literal keys) cancelled first, then each byte as typed with no key table (hex, so no argument tmux reads as its own), so the tmux prefix, `:` / `run-shell`, mode bindings, new windows and session switches are out of reach. Taking control re-checks the session runs with an agent in its pane; the client showing another session (the session ended, tmux moved it) ends the terminal |
| audit | each open, take and release → a `terminal` event by you on every card the session works on (owns, or is assigned to its agent name; a session on no card: the launcher log line only), and a launcher log line (`journalctl --user -u busyyaks-launcher`) |
| proxy | mode 2 / 3 with `public_host: allow`: the nginx template's `location = /api/terminal` passes the WebSocket upgrade (`bin/render-deploy` again after an update) |
| wire | the launcher's `attach` op on its socket: one JSON line `{ok, session, cols, rows, screen}`, then JSON lines both ways (`lib/busyyaks/terminal.rb`); the web relays it as WebSocket text messages |

## Git hosts (GitHub and Gitea)

Git hosts are optional and connected in the app, not in `.env`: **Settings → Git hosts** (`/settings/git-hosts`, also a
step of `/hello`). Paste a token (read-only public data is enough: `gh auth token`, or a fine-grained token with no
repository access) → the `github` service checks it with GitHub (`GET /user`, which also gives the login) → the token
is stored as a file in the `git-hosts` Docker volume, mounted into the `github` service and nowhere else (not `./data`,
not the projects mount); the login, the provider and the token's last four characters go into the database
(`git_host_connections`, one row per change). The web hands the token over through that service's socket
(`GIT_HOSTS_SOCKET`) and keeps nothing; the github service down → 503, nothing changed.

| state | what busyyaks does |
|---|---|
| nothing connected (a fresh install) | the `github` service reads nothing; `/github`, Today's merged-PR line, the PR flags on cards and the `/hello` check say "GitHub not connected — Settings → Git hosts"; an approval or handoff into a gate with `requires_green_ci` is refused with that reason (never "not read yet": nothing would answer) |
| connected | as before network, feed, merged PRs, PR states and CI checks, every `github_interval_seconds` / `github_ci_interval_seconds` |
| disconnected | the provider's token file is removed, a row with no login recorded for it; the stored snapshots stay |

**GitHub and Gitea at once.** One connection per provider, each its own card: GitHub keeps the public
repos, Gitea (one server) holds a private mirror. A card's PR is read from the host its URL names — a local PR from
Gitea (`https://<gitea host>/<owner>/<name>/pulls/<n>`), its public PR from GitHub (`…/pull/<n>`). Gitea asks for the
**server URL** (`https://host[:port]`: https only, no user, path, query or fragment) beside the token; the token needs
the scopes `read:user` and `read:repository`, plus `read:issue` for who closed a PR. The `github` service then polls
each connected host in its own loop with its own pause (`gh_pollers` row `pr_pollers` for GitHub,
`pr_pollers:<host>` for Gitea), so a GitHub rate limit never holds Gitea back. Gitea has no check runs: the CI gate
reads its commit statuses (`jenkins/ci`); a Gitea status `warning` reads as a failure and a `skipped` one says nothing (below);
a state nobody knows is refused, never read as green. Gitea sends no rate-limit headers, so none is shown for it. The feed, stars, follows and the merged-PR
list stay GitHub's. A repo on a connected Gitea is named `<host>/<owner>/<name>` (GitHub's stays `<owner>/<name>`);
its host must be connected, else a card's PR on it says "Gitea (<host>) not connected — Settings → Git hosts".

**Two remotes (a Gitea mirror as `origin`, GitHub as the public `upstream`).** Every link follows the host of the remote it
is built from, at the connection's own server URL (`lib/busyyaks/repo_web.rb`): the project page's repo link, a card's repo /
branch / file / commit / PR links (Gitea: `/src/branch/<b>`, `/pulls/<n>`; GitHub: `/tree/<b>`, `/pull/<n>`), report chips, the
`/commit/<sha>` redirect and the PR preview's "Open on …". A remote on a host that is not connected gets no link. Stays
GitHub-only, by design: the network feed, stars and follows, merged PRs, the bots and their webhook, the `owner_remotes`
examples (any `host/owner/` prefix works), and `bin/rename-project --repo` (a GitHub repo rename).

**Trust the server you connect.** The Gitea server URL is set by the operator, the `github` service sends the token
to it, and Settings shows up to 120 characters of its error body when a call fails — so connect only a server you
trust. IP literals and LAN hosts are allowed on purpose (a self-hosted Gitea is usually on one); https is required.

GitLab is listed as "coming soon": connecting it is refused. A new host is a new `Busyyaks::GitHosts::Provider` class
(`lib/busyyaks/git_hosts.rb`).

**Upgrading a deployment that had `GITHUB_LOGIN` / `GITHUB_TOKEN` in `.env`** (`bin/setup check` refuses them now):

```sh
docker compose up -d --wait web github                          # web migrates (git_host_connections), github opens its socket
docker compose exec -T github bin/git-hosts import-env < .env    # GitHub checks GITHUB_TOKEN; its login must equal GITHUB_LOGIN
$EDITOR .env                                                     # delete the GITHUB_LOGIN and GITHUB_TOKEN lines
bin/setup check
```

`bin/git-hosts show` prints the connection (and whether the token file is there); `bin/git-hosts disconnect` removes it.
`GITHUB_WEBHOOK_SECRET` stays in `.env` (the web's, [GitHub webhook](#github-webhook-wakes-the-pr--ci-polls)).

### The agents' login on the host

Settings → Git hosts is only what busyyaks **reads** with (its token never leaves the `github` service). What a session
on the host **pushes and opens PRs with** is the host user's own login, one per git host, set up once and used from any
directory; the board skill (`skills/busyyaks/core`, § Git hosts) tells every session to use it and never to ask for a token.

- **GitHub:** `gh auth login`, then `gh auth setup-git` (git's credential helper).
- **Gitea:** install [`tea`](https://gitea.com/gitea/tea) (releases with sha256 at `dl.gitea.com/tea`) on the launcher
  user's `PATH`. In Gitea create a token under Settings → Applications with the scopes `write:repository`, `write:issue`
  and `read:user`, and no admin scope. Then add the login so that the token never appears on a command line or in the
  shell history:

  ```sh
  read -rs GITEA_SERVER_TOKEN && export GITEA_SERVER_TOKEN
  tea login add --name <name> --url https://gitea.example.test --git-credentials
  unset GITEA_SERVER_TOKEN
  ```

  `--git-credentials` makes `tea` git's credential helper for that host. Check from outside any repo: `tea login status`
  and `git ls-remote https://gitea.example.test/<owner>/<name>.git`.
- A per-repo `credential.<url>.helper` in a repo's own git config overrides the host login; remove it with
  `git config --local --unset-all credential.https://gitea.example.test.helper`.

**What it means:** every session on the host can do what that account's token can do, in every repo the account
reaches. The board's rules about merging are instructions, not enforced by Gitea; for enforcement use branch protection,
or a separate account with access to selected repos. Sessions in a coi box do not get this login
([Sandbox](#sandbox-launchsandbox-each-session-in-its-own-coi-container)).

## GitHub webhook (wakes the PR / CI polls)

Card #472: the card links' PR flags (`gh_pr_states`) and the approval gates' CI (`gh_pr_checks`) are polled by the
`github` service every `github_ci_interval_seconds`. A GitHub webhook can wake that poll: a `pull_request`, `status`,
`check_run` or `check_suite` delivery marks the rows it names dirty, and the service reads just those within
`wake_seconds`. **Polling stays the only source of a state**: a delivery is never stored or believed, it only names
rows to read again, and it never creates one (only PRs someone already asked for within the poll window).

| | |
|---|---|
| config | `config/busyyaks.yml` `github_hook`, required, no default: `none` (off: no route, a POST is 404) or `{max_body_bytes: 1024..1048576, wake_seconds: 1..60}` — GitHub caps deliveries at 25 MB, but a `pull_request` payload (one PR, its body ≤ 65,536 characters) or a status / check payload is tens of KB; a bigger one → 413, which costs only the poll interval's latency |
| secret | `.env` `GITHUB_WEBHOOK_SECRET`, web service only: empty with `none`; when on ≥ 32 characters, no whitespace (`openssl rand -hex 32`). The web boot refuses on without a secret, and a secret with `none` |
| endpoint | `POST /api/github/hook` (`lib/busyyaks/github_hook.rb`). No session or CSRF token: the HMAC-SHA256 `X-Hub-Signature-256` over the raw body, compared in constant time, is its only authentication. Behind `HostGuard` like every route (GitHub sends the `PUBLIC_HOST` Host and no Origin). Refusals: body over `max_body_bytes` 413 · signature missing or wrong 401 · no `X-GitHub-Event` 400 · not `application/json` 415 · malformed payload 400. `ping` 200; any other event 204 (ignored) |
| marks | `pull_request` → that PR's `pr:N` state row and its `pr:N` / `merge:N` check rows; `status` / `check_run` / `check_suite` → the check rows whose head is that commit, the PRs the payload names, and the repo's `merge:*` rows. Repo matched case-insensitively. Column `dirty` (a counter, migration `20261208472000`): a poll clears only the mark it read |
| proxy | modes 2 / 3 only (GitHub must reach `https://<PUBLIC_HOST>`). The nginx template's `location = /api/github/hook` takes its body cap from the same `github_hook.max_body_bytes` (`bin/render-deploy` reads config/busyyaks.yml: one number, never a second one in nginx — its default 1m would 413 first) and passes `Host` unchanged; with `none` it answers 404 at the proxy. Re-render and reload nginx after changing `github_hook`. Localhost-only (mode 1): leave it `none` |

**Upgrading an existing deployment** (one with no `github_hook` yet): add both lines, even to keep the hook off —

```
# config/busyyaks.yml
github_hook: none
# .env
GITHUB_WEBHOOK_SECRET=
```

Without the config key every service stops at boot (`missing keys: github_hook`); without the env key compose refuses
to start the stack (`GITHUB_WEBHOOK_SECRET` unset) and the web boot says `GITHUB_WEBHOOK_SECRET not in the web
service's env`.

**Turning it on** (the operator, once per repo whose PRs the board tracks):

1. `.env`: `GITHUB_WEBHOOK_SECRET=$(openssl rand -hex 32)`; `config/busyyaks.yml`: `github_hook: { max_body_bytes: 1048576, wake_seconds: 5 }`.
2. `docker compose up -d --no-build web github` (the web boot checks the pair; the github service reads `wake_seconds`);
   modes 2 / 3: `bin/render-deploy nginx`, install it on the proxy host and reload nginx (the hook's location changes from
   404 to the proxied route with the body cap).
3. GitHub → the repo → Settings → Webhooks → Add webhook: Payload URL `https://<PUBLIC_HOST>/api/github/hook`, Content
   type `application/json`, Secret = the same value, SSL verification on, events "Let me select": Pull requests,
   Statuses, Check runs, Check suites. Or `gh api repos/<owner>/<repo>/hooks -f name=web -F active=true
   -f 'events[]=pull_request' -f 'events[]=status' -f 'events[]=check_run' -f 'events[]=check_suite'
   -f config[url]=https://<PUBLIC_HOST>/api/github/hook -f config[content_type]=json -f config[secret]=<secret>`.
4. **Live check**: GitHub → the webhook → Recent Deliveries: the `ping` delivery (sent on creation; or **Redeliver** it)
   answered **200** with body `{"ok":"pong"}`. A 401 = the secrets differ; 404 = `github_hook: none` at the app (JSON
   body) or at the proxy (nginx's page: re-render); 421 = the Host is not `PUBLIC_HOST`; 413 = over `max_body_bytes`.
   Then push to a PR a card shows: its delivery answers 200 `{"event":"pull_request","marked":N}` and
   `docker compose logs github` prints `hook woke the pollers polled=N` within `wake_seconds`.

Off again: `github_hook: none`, empty the secret, restart web + github, delete the webhook on GitHub.

## GitHub bots (`github_bots`: busyyaks-coder and busyyaks-reviewer)

Two GitHub Apps of your own, answering on the repos you list. Requests reach busyyaks through the webhook above; the
work runs in the coi sandbox. Both are required: the web boot refuses `github_bots` without `github_hook`, and the
web and bin/launcher refuse it without `launch.sandbox`.

| bot | asked by | makes | acts on GitHub with |
|---|---|---|---|
| coder | an issue labelled `label`, or a new comment mentioning `@<slug>` | a card in the **Backlog** (the board's first `parked` column) of the project whose work is pushed to that repo, plus a reply naming the card. One card per issue | sessions of `types` on that repo: `contents`, `pull_requests` and `issues` write. They push, open PRs and comment as `<slug>[bot]` |
| reviewer | a review requested from `<slug>[bot]` | a card in `column` and a session of agent type `type` (each request starts a new round), plus a reply | `contents` read; `pull_requests` and `issues` write. It comments or requests changes and **never approves** |

- **Who may ask:** only on `repos`, never a bot (an account of type `Bot`, or a `<slug>[bot]` login). A mention counts only from an `OWNER`, `MEMBER` or `COLLABORATOR` (GitHub's `author_association`); a label or a review request needs triage or write access on GitHub itself. Anyone else, an edited comment or another label is ignored, and the delivery's answer says why.
- **Untrusted text:** the issue's or PR's body and comments are never copied onto the card. The card holds the link, the number, the title (cut at the card-title limit) and who asked. The session reads the rest on GitHub as untrusted input.
- **Tokens:** bin/launcher is the only process that reads an App's private key (`private_key`, a host file, mode 0600; it refuses to start otherwise). For a bot session it mints an installation token for that one repo (1 hour, the bot's permissions). It writes the token into the session's stage, which coi mounts read-only: `github/hosts.yml` for gh, `github/git-credential` (served by a get-only helper, since the stage is read-only) and a `github/gitconfig` that commits as the bot. The agent gets only those paths (`GH_CONFIG_DIR`, `GIT_CONFIG_GLOBAL`). The launcher re-mints every token 15 minutes before it expires. A mint GitHub refuses refuses the launch.
- **Only the bot's own App:** a request counts only when it arrives in a delivery of the asked bot's App (`X-GitHub-Hook-Installation-Target-Type: integration`, `-ID` = its `app_id`). The repo's webhook also sends review requests and makes no second card.
- **Dedupe:** `github_bot_requests` (migration `20261231798000`) stores each delivery by GitHub's `X-GitHub-Delivery`, so a redelivery makes nothing.
- **Failures:** no project pushes to the repo, two projects do, or the board lacks the column → 422, nothing made. A reviewer launch the caps refuse, or a reply that fails, leaves the card; the answer carries `launch_error` / `reply_error`.

**Turning it on:**

1. Create two GitHub Apps (GitHub → Settings → Developer settings → GitHub Apps): **coder** with Contents, Pull requests and Issues read & write; **reviewer** with Contents read, Pull requests and Issues read & write. Webhook URL `https://<PUBLIC_HOST>/api/github/hook`, secret = `GITHUB_WEBHOOK_SECRET`. Events: Issues and Issue comment on the coder; Pull request on the reviewer. Generate a private key for each, save it on the launcher's host (`chmod 600`), then install each App on the repos.
2. Settings → Agents & launchers: add the reviewer's agent type (`type`). It needs `launchable: true`, no `under`, and `takes` = the type of `column` (it adopts that card). Its prompt starts with `Load the github-reviewer skill with your skill tool and follow it.`, the brief in `skills/busyyaks/github-reviewer/`.
3. `config/busyyaks.yml`: fill in `github_bots` (the commented example in `config/busyyaks.example.yml`). Restart the launcher (`systemctl --user restart busyyaks-launcher`), then `docker compose up -d --no-build web`.
4. **Live check:** label an issue with `label`. Its delivery answers 201 `{"bot":"coder","card":N,…,"replied":true}`, the card is in the Backlog, and `<slug>[bot]` has replied on the issue.

Off: `github_bots: null`, restart the launcher and web, and uninstall the Apps.

## A gate that waits for green CI

**Default: no gate asks CI.** The operator's Approve and an agent's `kanban_handoff` into a gate go through whatever
the PR's checks say. Each GATE column opts in on its own with `requires_green_ci: true` (engine Schema v16,
`board_columns.requires_green_ci`); the host-wide `config/kanban.yml` `approval.requires_green_ci` is gone and refused
at boot, naming the move.

| | without it (default) | `requires_green_ci: true` on the gate |
|---|---|---|
| `kanban_handoff` into the gate | moves the card | taken when the step's checks are green, queued or still running on the head handed over (the card waits held "waiting for CI" / "CI queued since …"); unread / red / stuck → refused ("hand off once CI is green"); from inside the gate, before the Approve, the agent hands off again in place |
| **Approve** (or the step's own transition) | approves | CI running: the card dialog's Approve reads "Approve once CI passes" and STORES the approval (`when_green`) — the notifier pass approves it by itself on green CI at the same head (a new commit, Cancel, Force or a drag clears it); red, no checks, no PR, an unread CI: refused 422 naming the PR and its state |
| a drag along the step | approves | approves, logged "(dragged: CI not asked)" |
| Force | not shown | approves, logged "(forced: CI not asked)" |
| "N waiting for you" | the card counts | counts only while its Approve would pass now, else "waiting for CI" (`gate_hold`) |
| notifier watch pass | — | the step's checks asked ahead (prefetch), the gate guard, a red CI pings the owner once |

**Set it up**

1. The project's workflow names, under `ci_required`, the checks of every repo whose PRs the gated cards are assigned
   (§ CI checks below) — an unlisted repo refuses the gate with "no required CI contexts for <repo>".
2. Tick the gate: the board's **Workflow** button → select the gate column → **Requires green CI** → Save. Or in the
   repo's `.busyyaks/workflow.yml` (the writer applies it within `writer_sync_seconds`):

   ```yaml
   columns:
     - { key: staging_deploy_check, label: "Staging: Deploy check", type: gate, requires_green_ci: true }
   ```

   Only a `gate` column takes it (`true` on another type is refused, the board keeps its last shape and its header
   says why); the step it gates is the gate's one forward operator exit.
3. Check it: hand a card off into that gate while its PR's CI is red — refused with the state; green — accepted, and
   Approve answers at once.

**What a ticked gate reads** (`CiChecks::Port#approval_checks`, the card's ASSIGNED PRs — `kanban_pr_assign`):

| project | the board's first step | a later step before the final (e.g. Deploy check after the merge) | the final step |
|---|---|---|---|
| enrolled (`git mirror-init`: `local` + `public` PRs) | every `local` PR open, its head green | every `local` PR merged, its merge commit's required checks green | every `public` PR open and green, once the local PRs are merged |
| any other (`pr` PRs) | every `pr` PR open, its head green | each `pr` PR as it stands: still open → its head green (as before the merge); merged → its merge commit's required checks green (`gh_pr_checks` `merge:<N>`, never the head); closed unmerged or not found → refused, named repo#N | every `pr` PR open and green |

A PR merged ahead of the board's first step is left out there (nothing to approve on → refused "no PR whose checks
could be read"); the merge commit is never replaced by the PR head.

**Which gates**: those where an approval on red CI would ship something broken — on a staging → main board (Staging:
Human review → Staging: Merged → Staging: Deploy check → Main: Human review → Awaiting merge) typically Staging: Deploy
check (the merged staging PR's merge commit) and Main: Human review (the main PR's head). Leave a gate unticked where
a person looks first and CI is not the question.

**Upgrading a deployment** (in this order — after the migration no gate asks CI, whatever `approval` said):

1. Before the restart: delete `approval:` from `config/kanban.yml` (every service refuses to boot with it, naming
   this move).
2. Back up the database (§ The database), deploy: migration `20261221584000` = Schema v16.
3. On every board that had green CI first: **Workflow** → each gate that should keep asking → **Requires green CI**
   → Save (or `requires_green_ci: true` in its `.busyyaks/workflow.yml`).
4. Check one: the board JSON's `rules.green_ci` lists exactly the ticked gates
   (`GET /api/projects/<slug>/workflow` → `rules.green_ci`).

## Continuous integration on GitHub and Gitea Actions

One workflow, `.github/workflows/ci.yml`, for both: Gitea reads `.github/workflows` when `.gitea/workflows` has no file,
so no `.gitea/workflows` exists (a file there would shadow it). It is the maintainer's Jenkins pipeline as a matrix over
`scripts/ci/stages` (one list for `test.sh`, the `Jenkinsfile` and the workflow); the jobs: `config` (a tiny job on
`ubuntu-latest` — a label GitHub and every Gitea act_runner setup offers —, which reads the lists and fails saying so
when `CI_GATES_RUNNER` or `CI_INSTALL_RUNNER` is unset), `gates` (a job per gate stage, `fail-fast` off), `install` (a job per install stage,
after the gates, each on a rootless dockerd that `scripts/ci/rootless-docker` starts for the job), `audit` + `alert` (the daily run) and **`ci`**, the one job a gate requires: green only when every other job
succeeded (`scripts/ci/summary` decides: a job skipped on the daily run is fine, a skipped one that had to run is not). It runs for every pull request and for a push to the repository's default branch (`github.event.repository.default_branch`; a push to another branch skips every job, and its last job is then not named `ci`: GitHub takes a skipped check for a passed one, so a skipped `ci` would meet the requirement before the pull request's run ends. GitHub lists that skipped job under the raw text of its `name:` expression), so no branch is named in the file. The commit status is `ci` on GitHub and `ci / ci (push)` /
`ci / ci (pull_request)` on Gitea — a Gitea repo's `ci_required` is `ci / ci` (§ CI checks reads either event).
**Upgrading:** a `ci.required` / `ci_required` entry for a Gitea repo that names `… (pull_request)` or `… (push)` must drop the suffix, or it never matches (the `github` service reads the context without it).

| Setting (repository variable / secret) | |
|---|---|
| `CI_GATES_RUNNER` | required, no default. The `runs-on` label of the gate jobs and the daily audit: a machine with Docker and `scripts/ci/runner.env`'s CPUs. On Gitea: throwaway VMs, runners whose user has a rootless Docker daemon of its own, or one label both carry (a job goes to whichever is free); never a runner that shares the host's Docker. GitHub's public repo: `ubuntu-latest`. An empty `runs-on` would never schedule, so `config` fails instead |
| `CI_INSTALL_RUNNER` | required, no default (`config` fails naming it). The `runs-on` label of the install jobs: one throwaway VM per job with passwordless sudo (what else it needs: `CI_REGISTRY_MIRROR` below). GitHub's public repo: `ubuntu-latest`. The same label as `CI_GATES_RUNNER` when that one names such VMs |
| `CI_ON_PRIVATE` | `true` to run on a private repository; otherwise the whole run is skipped there (no minutes spent), and a skipped `ci` satisfies a required check of the host's branch protection — never a busyyaks gate, which reads it as not reported |
| `CI_REGISTRY_MIRROR` | required by the install stages: the registry mirror URL the daemon pulls through, or `none` (`scripts/ci/machine-run` refuses an empty value, and a daemon whose mirrors differ). The daemon `scripts/ci/rootless-docker` starts gets this mirror in its `daemon.json` (`none` writes none), so `machine-run`'s check agrees. The install jobs' runner (`CI_INSTALL_RUNNER` above; a `rootless-docker down` step stops the daemon, disables linger and removes the `daemon.json` it wrote when unchanged, but a reused runner is not supported) needs apt, systemd, curl and gpg, and an ubuntu or debian `/etc/os-release`. The script installs `slirp4netns` (the rootless network driver, from Ubuntu's own archive) beside uidmap and dbus-user-session, and refuses to start the daemon unless slirp4netns (>= 0.4.0) or pasta works: without one dockerd runs in the host network namespace and its iptables fails with `Permission denied`. Docker itself may be Ubuntu's `docker.io`: when `docker-ce-rootless-extras` is missing and no apt source for download.docker.com exists, `rootless-docker` adds Docker's (`deb [signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/<ID> <codename> stable`), writing the key only if its fingerprint is Docker's published `9DC8 5822 9FC7 DD38 854A E2D8 8D81 803C 0EBF CD88`; another OS or a wrong fingerprint fails the step. On Ubuntu 24.04 (`kernel.apparmor_restrict_unprivileged_userns=1`) it also makes sure an AppArmor profile lets the `rootlesskit` binary use user namespaces, as Docker documents (nothing else is needed for AppArmor on Ubuntu 24.04: its stock profiles cover rootlesskit and slirp4netns): Ubuntu 24.04's `apparmor` package already ships one for `/usr/bin/rootlesskit` (`/etc/apparmor.d/rootlesskit`), and when any top-level file in `/etc/apparmor.d` attaches the binary's path the script writes and loads nothing (a second profile for one path is ambiguous; a profile it wrote on an earlier run beside it is removed), otherwise it writes and loads (`apparmor_parser -r`) its own — without it rootlesskit fails with `permission denied` and the daemon's unit never starts; it then `sudo modprobe`s, as a precaution, the kernel modules Docker's iptables-nft rules and bridge use (`nf_tables`, `nft_compat`, `nft_chain_nat`, `nf_nat`, `nf_conntrack`, `xt_MASQUERADE`, `xt_addrtype`, `xt_conntrack`, `xt_nat`, `bridge`, `veth`: the daemon runs in a user namespace and cannot load them itself, though a runner that has them already loaded is the usual case; a module modprobe refuses fails the step by name, so the runner's kernel must have them); on every runner it writes a user-unit drop-in (`~/.config/systemd/user/docker.service.d/busyyaks.conf`, `DOCKERD_ROOTLESS_ROOTLESSKIT_DETACH_NETNS=false`; refused if a file with other content is there, removed by `down` when unchanged) before the daemon starts, because `dockerd-rootless.sh` 29.10 starts rootlesskit with `--detach-netns` and Ubuntu's `docker.io` 29.1.3 does not run its iptables inside that namespace (`Permission denied`); the cost is slower pulls and builds and no `docker run --net=host` in that daemon, and the step dies if the unit's environment lacks the variable; when the daemon still does not come up, the step prints the unit's journal (300 lines), its status and its definition with drop-ins (`systemctl --user cat`), the kernel's AppArmor denials (`sudo journalctl -k`, else `sudo dmesg`), the `aa-status` lines for rootlesskit / slirp4netns / pasta / unprivileged_userns, the AppArmor label of each rootlesskit / dockerd / slirp4netns / pasta process, and a probe (`iptables-nft` in a fresh rootlesskit namespace: its label, capabilities and the call that failed) before failing (`scripts/ci/rootless-docker`: uidmap, dbus-user-session, docker-ce-rootless-extras, `dockerd-rootless-setuptool.sh install`, `DOCKER_HOST` exported; `machine-run`'s rootless check is unchanged) |
| secret `CI_GITHUB_READ_TOKEN` | any forge but GitHub: a read-only GitHub token for the `audit` stage's libgit2 release list (on GitHub the run's own token reads it). Only the `audit` stage sees a token — and it runs the change's code, so on Gitea a same-repo PR's code runs with it: the secret must be a GitHub token with no permission, and the Gitea repo private, with no fork PRs built |

Jenkins picks its forge credential by the same rule (`scripts/ci/forge kind`, decided once in Checkout): an origin on
`github.com` uses the Secret Text `github-pat` as `FORGE_TOKEN` (status, default branch, branch head, base fetch, the
daily alert); any other host uses `gitea-token` (a Gitea token that may read the repo, post statuses and open issues).
The GitHub token is never sent to Gitea. The audit stage always reads api.github.com and runs the change's code, so it binds a separate read-only Secret Text,
`github-read`, as `CI_GITHUB_READ_TOKEN` on both forges — never `github-pat`. A credential the controller does not hold fails the build naming its id.

The forge calls (a commit status, the default branch, the branch head, the base fetch, the daily issue alert) are
`scripts/ci/forge`, for Jenkins and the workflow alike: the forge is the checkout's `origin` host — `github.com` is GitHub,
any other host is Gitea (`<host>/api/v1`); an origin it cannot read fails with the reason. An `http://` origin is refused for every call that sends the token, and the daily alert follows an issue list's next page only inside the forge's own API, for at most 50 pages. Its env: `FORGE_TOKEN` (never on
a command line), `FORGE_SHA`, `FORGE_BUILD_URL`. README badges stay a GitHub gist, published from the default branch of
whichever forge.

## CI checks (the approval gate)

Card #470: the `github` service reads a card's assigned PR checks for the approval gate (`lib/busyyaks/ci_checks.rb`,
table `gh_pr_checks`); what counts as a required check is each project's own (`ci_required`, stored with its board), the
stuck limit is host-wide (`config/busyyaks.yml` `ci`).

| | |
|---|---|
| where | `ci_required: { <owner/name or host/owner/name>: [<check>, …] }`, an optional top-level key of the project's `.busyyaks/workflow.yml` (and a section of the board's **Workflow** editor): the checks that gate each repo's PR. A repo on a connected Gitea is keyed `<host>/<owner>/<name>` (`github.com/…` is refused: GitHub's is `<owner>/<name>`); repo names are case-insensitive. List every repo whose PRs are assigned to cards (the private local repo, the public one, the engine's). A check name is one line, as the forge reports it (it may hold commas and spaces: `CI / Tests (linux, arm64)`). A board whose gate column has `requires_green_ci: true` is refused on save without `ci_required` (the template and a session board never carry one; a sub-board has none of its own: its cards are judged by the repo's checks) |
| host config | `ci: { max_pending_minutes: 1..1440 }` (required, no default). The old `ci.required` key is refused at boot, naming where it moved |
| applies | read from the stored boards at every poll tick and every read: a save applies at the next `github_ci_interval_seconds` tick, with no restart; every read asks the current lists first: a repo no list names any more (an edit removed it, its project turned absent, a conflict) is refused at once, and a stored answer read at or before the save is served as "not read yet" until the poller re-judges it, never as the old verdict. Only present projects count (not the template, a session board or a sub-board). Two projects naming one repo must name the same checks: otherwise every row of that repo says "ci_required of <repo> differs between projects: …", and one unreadable board refuses only its own repos |
| coverage | a repo no project lists stops nothing: the local or public repo of an ENROLLED project (`git mirror-init`'s guard remotes, as the scanner read them) that is not listed is shown on `/github` ("CI contexts not configured for <repo>") and in the `github` log at start; a card whose PR is on any unlisted repo has its handoff / Approve refused with "no required CI contexts for <repo>: no project's .busyyaks/workflow.yml ci_required lists it". Every other project's PRs are still polled |
| CLI | `yaks ci required <owner/name>` prints the repo's checks from the current directory's project workflow file (a linked worktree reads its main checkout's, where the git-ignored file lives); a missing file or an unlisted repo is refused naming the file. It prints the FILE; the gates read the stored board, which the writer brings in line with the file: the two differ while the writer has not applied an edit yet or refuses the file (the board's workflow-file line says which) |
| upgrading | the key `ci.required` moved into each project. In this order: (a) back up, then add `ci_required` (the same map, its repos) to each project's `.busyyaks/workflow.yml`: until the update the running version shows "unknown key ci_required" for that file and keeps the stored shape (the Workflow editor refuses to save meanwhile); (b) check that every repo of the old `ci.required` is named by a project's file with the same checks (compare repo names case-insensitively and the checks as sets, for every project that names the repo; a repo left out refuses every handoff and Approve of its PRs), then delete `ci.required` from `config/busyyaks.yml`; (c) update. The new writer applies the files on its first pass: between the start and that pass the gates answer "no required CI contexts for <repo>". A service restarted between (b) and (c) refuses to boot on the old version, so (b) comes directly before (c) |
| required vs informational | only the listed contexts (a commit status `context`, e.g. `jenkins/ci`, or a check run `name`) gate: all finished and none failed → green. Another check is informational: its failure is named in the refusal / gate line, never a refusal. A required context that has not reported → "required … not reported", not green |
| Gitea Actions contexts | Gitea Actions posts one status per job and event, `<workflow> / <job> (<event>)` (`ci / ci (push)` on a merge commit, `ci / ci (pull_request)` on a PR head). The `github` service reads it as `<workflow> / <job>` (a context with no ` / ` in it, `jenkins/ci`, is kept as it is), so one `ci_required` entry — `ci / ci` — holds for both. Each job is read by its last status. A `skipped` job (its event did not apply: a push to a PR's branch skips every job) ran nothing, so it counts for nothing: a required context with only skipped jobs is **not reported** and the gate waits; a real result on the sha stands, whichever was posted first. When both events posted a result the newest (`updated_at`, then `created_at`) is the one read; two at the same instant with different states, or a time that cannot be read, refuse the row rather than guess |
| Gitea status states | `success` → success, `skipped` → not reported (a skipped check run on GitHub too), `pending` / `running` → pending, `failure` / `error` / `warning` → failure (a warning is not green); any other value is refused on the row, never read as green |
| CI states | the operator sees **queued**, **running**, **passed**, **failed** and **could not be read** (unread / poll error) as different states. A required check that is unfinished, or not reported while another check of its workflow (context prefix `<workflow> / `; a context with no prefix: any check on the commit) is unfinished (Gitea posts nothing for a job behind `needs` for a while), is "not finished": **stuck** (below), else **running** (`pending`, "running: …") when one of them runs, else **queued** (stored state `queued`, "queued since <UTC>: …", tag "checks queued"). A required check not reported with no unfinished check of its workflow (an unrelated workflow's job says nothing about it) stays `nochecks`; the card's PR row also lists the required checks' builds as CI links in the links rail, one link per CI run (an Actions job URL `…/actions/runs/<run>/jobs/<n>` or `…/job/<n>` is its run's `…/actions/runs/<run>`, "Actions run <run>"; the card's own `ci_url` on the same run hides it) (only for a read on the PR's own head; the state stays on the PR row) |
| queued vs running | a GitHub check run is queued when its `status` is queued / waiting / requested / pending, running when in_progress (any other value is refused on the row). Gitea reports a queued and a running Actions job both as `pending`; only the description tells them apart (Gitea's `services/actions/commit_status.go`): "Waiting to run", "Waiting for needed jobs" and "Blocked by required conditions" on an Actions context (`<workflow> / <job>`) are queued, "In progress" and "Canceling" are running; any OTHER description on a pending Actions context (an empty one too) is unfinished — never green, never queued — and the row's detail says so (`<context>: state text not recognised: "<text>"`, the text cut to 80 characters; on the PR row's hover and in the gate's reason); every other CI (`jenkins/ci`) is running, no note. The engine sees a queued CI as `pending` with the reason "CI queued since 18:14 UTC · PR #N" (short, for the board card: the state first; the day as `12-12 18:14` when it was not today, with the year only when it is not this year; `CI queued · PR #N` without a time): a handoff into the gate is taken and the card held until green; an Approve is refused with the same words |
| stuck | a RUNNING required check pending longer than `max_pending_minutes` (since its pending status was posted / its run started) → state `stuck`: the gate holds it and pings the owner once per stuck build ("CI stuck — jenkins/ci pending since …"). A required check that is queued or not reported counts a running check of the SAME workflow (context prefix `<workflow> / `; a context with no prefix: any running check on the commit) the same way. Queued time never counts: a job queued for hours is queued, not stuck |
| pages | every page of the commit's statuses and check runs is read (GitHub's `total_count`); a list GitHub counts but does not hand over whole is refused, never taken for green |
| ci_url | a handoff's `ci_url` must be a build URL (`target_url` / `details_url`) of a required check on the head it hands over; checked at the handoff only (an older build is refused there); the Approve and the watch passes take any green build of the required checks on the head, so a rebuild after the handoff never parks the card |
| errors | one PR whose read fails (GitHub's error, or any other) keeps its error on its row; the rest of the batch is still read |
| queued runs | a check run has no `created_at`, and a queued one may have no `started_at`: it is then queued since the later of its check suite's `created_at` and the first poll that saw that run (by id) pending (`gh_pages` `ci:seen:…`: a re-run reuses the old suite, so it is queued since it appeared); a finished required check with no completion time is refused on its row |
| the watch | the notifier's watch pass keeps the `pr:<N>` checks row of every open PR assigned to a card asked, so the poller has it read before the card's first handoff (which used to be the first to ask and was refused "not read yet"); a merged or closed PR's row is not asked, nor is a PR of a repo no project lists in `ci_required` (the poller could only store "no required CI contexts" on every run). Every open assigned PR of a repo that does have `ci_required` costs its CI reads (statuses, check runs) on each poll |
| builds | the required checks' build URLs; for a required check not reported yet, also the unfinished checks' URLs of its workflow (a handoff's `ci_url` can match them) |

## Reading the scanned repos

Every service reads a repo under `PROJECTS_ROOT` only through `bin/git-read` (`lib/busyyaks/git_read.rb`): one
child process per read, libgit2 through the rugged gem, built in the image against the libgit2 version the
`Dockerfile` pins (no SSH / HTTPS transport, the system zlib, POSIX regex; CI's `audit` stage fails when libgit2 ships a
newer security release). No long-lived process runs the git CLI on a scanned repo or loads libgit2 itself.

| a crafted repo | what happens |
|---|---|
| its config names a program (filter driver, textconv, `diff.external`, fsmonitor, pager, hooks) | libgit2 runs none of them |
| `commondir`, alternates, a `gitdir:` file or a symlinked git file pointing out of the projects root; `core.worktree`; sparse checkout; an `include` / `includeIf` in its config; a FIFO where a git file should be | refused before libgit2 opens it: an error on that repo |
| anything that still hangs or grows (a FIFO named by `core.excludesFile`, a huge diff) | the child is killed at `GIT_READ_TIMEOUT_SECONDS` / `GIT_READ_CPU_SECONDS` / `GIT_READ_MEMORY_BYTES`; a file over `GIT_READ_MAX_BLOB_BYTES` is never loaded (binary, said so) |

The child starts with an empty environment (no token or secret of its service: a repo's config can make libgit2 read
any file the child can, `/proc/self/environ` included) and cwd `/`. **Global excludes** (card #280): with no HOME the
child would never see your global excludes file, and every file it lists (editor swap files, `.claude/settings.local.json`)
would count as dirty although `git status` on the host says clean. `.env` `GIT_EXCLUDES_FILE` names that file — the one
`git config --global core.excludesFile` names, else git's default `~/.config/git/ignore`, written out; none → an empty
file you create — and compose mounts it read-only into every service as the only file of `GIT_EXCLUDES_DIR`
(`/etc/busyyaks/git/ignore`, `create_host_path: false`: a missing file stops the services). The child hands that dir
to libgit2 as its XDG config dir and refuses it holding anything but `ignore` (an XDG `config` would be read as git
config), an `ignore` that is a symlink, a FIFO or over 1 MiB. Never guessed: `bin/setup check` refuses an empty,
relative, missing or symlinked value. A repo's own `core.excludesFile` still wins, as in git. A single-file bind
mount keeps the inode it was given: an editor that saves by rename (write a new file, move it over) leaves the
containers on the old content — after editing it, `docker compose up -d --force-recreate --no-build web mcp scanner
github notifier writer`. A failed read keeps the repo's last good row with
the reason (`projects.git_error`) and names the repo in the scan's error on the dashboard.

**Upgrading a deployment** (one with no `GIT_EXCLUDES_FILE` yet) — before the update, or compose stops every service
on `${GIT_EXCLUDES_FILE:?}` (neither `yaks update` nor a by-hand `docker build` + `docker compose up` runs `bin/setup check`):

```sh
git config --global --type=path core.excludesFile   # prints the file → use it; prints nothing → ~/.config/git/ignore if it exists
: >> /path/to/that/ignore                 # none at all → create an empty one
readlink -f /path/to/that/ignore        # a symlink (dotfiles) → use the file it prints: the value must be the plain file
echo "GIT_EXCLUDES_FILE=/path/to/that/ignore" >> .env   # absolute, a plain file (no symlink)
bin/setup check                           # refuses an empty, relative, missing or symlinked value
```

Then update / deploy as usual.

**Remaining risk.** The containment checks run before libgit2 opens the repo and again after it; a process on the
host that can write under `PROJECTS_ROOT` can still swap a symlink between them. What it reaches then is what the
child can read with no secrets in its environment, inside its limits. The host side still runs the git CLI in three
places: the launcher's `create` (`git init` / `git clone` of a URL the operator gives), the daily report's runner
(its own git tool) and `yaks update` (busyyaks's own checkout only, with `Updates::GIT_ENV` and a per-call timeout;
§ Updates).

## Updates (`yaks update`, Settings → Updates; card 536)

**Updating to the version with `MCP_BOARD_TOKEN` (2026-11-24), once:** the updater that runs is the one already
installed, and it has no `setup` step yet — run `bin/setup secrets` in the checkout first (it appends and writes the new
bearer, keeps every value set), then update. Every later update runs `bin/setup secrets` itself, before its backup.

**One new required key** in the gitignored `config/busyyaks.yml` — every service refuses to boot without it (`Config`:
"missing keys: updates"), the launcher's `update` op answers 422 naming it:

```yaml
updates: { remote: origin, branch: main, tags: "v*", channel: tags, check_minutes: 360 }
```

The MCP call log (card 823) adds a second required key, `mcp_calls: { retention_days: 30 }` (1..3650; rows older than
that are deleted): add it before the update, or every service refuses to boot with "missing keys: mcp_calls".

`remote` = a git remote of THIS checkout, `branch` = what `yaks update --main` follows, `tags` = the release glob (one
`*`, the rest a version), `channel` = `tags` (a release install) or `branch` (a box that runs the branch), what the
dashboard's notice counts. Add it before deploying the change that introduces it.

- The check and the update are the host's: `bin/launcher` op `update` (`status` · `check` · `apply`) reads
  `config/busyyaks.yml` on every call and writes `LAUNCHER_STATE_DIR/update-check.json`; `apply` starts `bin/yaks update
  --expect <sha>` detached (log `LAUNCHER_STATE_DIR/update-<UTC>.log`), which records each step in `update.json` and
  holds `update.lock` for its life. No container runs this git; the host's `bin/yaks update` does, on this checkout only.
- **Git hardening**: every update git call runs with `Updates::GIT_ENV` — command-scope config (no fsmonitor, hooks
  `/dev/null`, no `ext::` transport, plain `ssh`, no credential helper / askpass / pager, no submodule recursion, no signature check or gpg program), the
  system and global config not read (a private remote goes over ssh). The check first reads the checkout's own
  `.git/config` (`git config --local --no-includes --list`, which runs nothing) and refuses, naming it, any key `-c`
  cannot reset: `filter.*`, `url.*`, `include.*`, `includeIf.*`, `credential.<url>.helper`,
  `remote.<r>.uploadpack/receivepack/vcs/proxy`, `http[.<url>].proxy`, `core.gitProxy`, `core.worktree`, `gpg.*` — remove it
  (`git config --unset …`) and check again. The page shows the URL git fetches from (`git ls-remote --get-url`).
- Refused, nothing changed: tracked files changed, a commit the target lacks (`diverged` / `ahead`), the checkout on a
  branch other than `updates.branch`, the target moved since the page showed it, a local tag that differs from the
  remote's (git's own "would clobber existing tag"), another update running.
- **Trust boundary**: an update runs the remote's code on this host — `docker build` of its Dockerfile, its
  `deploy/install-launcher.sh`, then the services. Whoever can push to `updates.remote` (its branch, or a `v*` tag on
  the tags channel) can run code here once the operator presses Update (or runs `yaks update`). Point it only at a
  remote whose push access you trust; the page shows the exact commit before you press, and the launcher refuses a
  target that moved since.
- A record left `running` / `starting` with no update alive (the lock free: killed, host restarted) is shown as
  `interrupted` with its step and log, and holds nothing back.
- After a failure past `up`: `git checkout <from>` (the record's), restore the backup it names (§ The database), then
  `docker build -t busyyaks:local .`, `docker compose up -d --wait --no-build web mcp scanner github notifier`,
  `deploy/install-launcher.sh`. A migration whose `down` refuses: restore the backup instead (§ The database).

## Rollback

Remove the nginx symlink and reload nginx, or remove the `[busyyaks]` block from `frpc.ini`. The app is still served
on `127.0.0.1` (mode 1).
