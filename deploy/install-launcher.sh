#!/usr/bin/env bash
# Installs bin/launcher as a systemd --user service.
set -euo pipefail
dir=$(cd "$(dirname "$0")/.." && pwd)
# Linux with a systemd user manager; each tool the launcher runs, by name
[ "$(uname -s)" = Linux ] || { echo "bin/launcher runs on Linux only (it reads /proc); this is $(uname -s)" >&2; exit 1; }
command -v systemctl >/dev/null || { echo "systemctl not on PATH: the launcher is a systemd --user unit" >&2; exit 1; }
systemctl --user show-environment >/dev/null 2>&1 \
  || { echo "no systemd user manager for $(id -un) (systemctl --user fails): log in through a session, or loginctl enable-linger" >&2; exit 1; }
for c in git claude; do
  command -v "$c" >/dev/null || { echo "$c not on PATH: bin/launcher needs git and the claude CLI" >&2; exit 1; }
done
# the checkout's Ruby, or install.sh's packaged binary (BUSYYAKS_BIN): prog, render_unit
. "$dir/deploy/host-program.sh"
for f in .env config/busyyaks.yml config/kanban.yml; do
  [ -f "$dir/$f" ] || { echo "$dir/$f missing: run bin/setup, then bin/setup check (README Quickstart)" >&2; exit 1; }
done
# the containers run as HOST_UID:HOST_GID and talk to this user's socket in LAUNCHER_RUN_DIR (mode 0600, the dir 0700;
# mounted only into web, mcp and notifier; outside PROJECTS_ROOT and this checkout, which containers mount too)
# (bin/env: the one .env reader — a malformed .env stops here, naming the line; an empty key stops it naming each:
# LAUNCHER_STATE_DIR and CLAUDE_SESSIONS_DIR are the .env group 3 values the README says to fill before this)
vars=$(prog env HOST_UID HOST_GID LAUNCHER_RUN_DIR PROJECTS_ROOT LAUNCHER_STATE_DIR CLAUDE_SESSIONS_DIR) \
  || { echo "fill those in .env (group 3, the host launcher), then run this again" >&2; exit 1; }
eval "$vars"
[ "$HOST_UID:$HOST_GID" = "$(id -u):$(id -g)" ] \
  || { echo ".env HOST_UID:HOST_GID is '$HOST_UID:$HOST_GID', this user is $(id -u):$(id -g): the containers could not reach the launcher socket" >&2; exit 1; }
# the launcher's own start checks (bin/launcher --check: .env, config/busyyaks.yml with launch.tmux, the run dir —
# LauncherRules.run_dir!: created 0700, this uid's, outside both — and the state dir): one definition
prog launcher --check || exit 1
path=$(unit_path "$(dirname "$(command -v claude)")")
dest=~/.config/systemd/user; mkdir -p "$dest"
render_unit "$dir/deploy/busyyaks-launcher.service" launcher "$path" >"$dest/busyyaks-launcher.service"
systemctl --user daemon-reload
systemctl --user enable --now busyyaks-launcher.service
systemctl --user restart busyyaks-launcher.service
sleep 1
# the unit must be running now; its full status is printed only when it is not (no pipe to `head`: under pipefail
# the SIGPIPE it sends systemctl made a successful install exit 141)
if ! systemctl --user is-active --quiet busyyaks-launcher.service; then
  systemctl --user --no-pager status busyyaks-launcher.service >&2 || echo "(systemctl status exited $?)" >&2
  echo "busyyaks-launcher.service is not active after the restart: see the status above and journalctl --user -u busyyaks-launcher" >&2
  exit 1
fi
echo "busyyaks-launcher.service: active"
