#!/bin/sh
# busyyaks in one command (card 777): Docker, git and this script. No Ruby, no tmux, no Node on the host.
#
#   curl -fsSL https://raw.githubusercontent.com/robertziel/busyyaks/main/install.sh | sh -s -- --projects-root ~/projects
#
#   --projects-root DIR   the directory that holds your git repos (asked on the terminal when not given)
#   --dir DIR             where busyyaks is installed (default: ${XDG_DATA_HOME:-~/.local/share}/busyyaks)
#   --version TAG         a release tag (default: the latest release)
#   --assets DIR          take the release files from DIR instead of downloading them (a build of scripts/build-binary)
#   BUSYYAKS_REPO=URL     (env) the GitHub repo the release comes from — the one default: https://github.com/robertziel/busyyaks,
#                         this script's own upstream (a fork's install.sh points it at the fork)
#
# Trust: the source is a git checkout of the tag, the binaries are checked against the release's SHA256SUMS — fetched
# from the same release over https, so it catches a broken download, not a tampered release (no signature yet).
#
# Run it again to update: the checkout moves to the release, the binary and tmux are replaced, the stack restarts.
#
# What it does, each step stopping the install naming what failed:
#   1. checks the platform (linux x86_64 or arm64) and the tools (docker + compose, git, curl,
#      sha256sum, a systemd user manager)
#   2. the release's source → <dir> (git clone; an existing install: fetch + checkout of the tag, refused when the
#      checkout has local changes)
#   3. the release's files → <dir>/libexec: busyyaks (the host programs, one executable with its own Ruby) and tmux
#      (static), each checked against the release's SHA256SUMS before it replaces the one there
#   4. bin/setup --projects-root (secrets, host paths: nothing left to fill), launch.tmux = the bundled tmux, bin/setup check
#   5. docker compose up (the six services; the image is built here, a few minutes the first time)
#   6. the collector and launcher as systemd --user units running the binary (deploy/install-*.sh with BUSYYAKS_BIN)
#   7. ~/.local/bin/yaks: the command line, the binary with its install named
set -eu

REPO=${BUSYYAKS_REPO:-https://github.com/robertziel/busyyaks}

die() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }
say() { printf '==> %s\n' "$*"; }
usage() { die "usage: install.sh --projects-root DIR [--dir DIR] [--version TAG] [--assets DIR] [--no-sandbox]"; }

projects_root='' dir='' version='' assets='' no_sandbox=''
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-sandbox) no_sandbox=1; shift ;;
    --projects-root | --dir | --version | --assets)
      if [ "$#" -lt 2 ] || [ -z "$2" ]; then usage; fi
      case "$1" in
        --projects-root) projects_root=$2 ;;
        --dir) dir=$2 ;;
        --version) version=$2 ;;
        --assets) assets=$2 ;;
      esac
      shift 2 ;;
    *) usage ;;
  esac
done

case "${HOME:-}" in /*) ;; *) die "HOME is not an absolute path (got '${HOME:-}')" ;; esac

# 1. platform and tools
os=$(uname -s) arch=$(uname -m)
case "$os-$arch" in
  Linux-x86_64) platform=linux-x86_64 ;;
  Linux-aarch64 | Linux-arm64) platform=linux-arm64 ;;
  *) die "no busyyaks binary is built for $os $arch yet (linux x86_64, arm64): install from a checkout instead (README § Install from a checkout)" ;;
esac
for c in docker git curl sha256sum systemctl; do
  command -v "$c" >/dev/null 2>&1 || die "$c is not on PATH: busyyaks needs Docker (with compose), git, curl, sha256sum and systemd"
done
docker compose version >/dev/null 2>&1 || die "docker compose does not run: install Docker's compose plugin (2.20+)"
# the launcher's install refuses without it (it starts Claude Code sessions): said before anything is downloaded
command -v claude >/dev/null 2>&1 || die "claude is not on PATH: busyyaks starts Claude Code sessions — install it first"
docker info >/dev/null 2>&1 || die "docker info fails: is the daemon running, and may $(id -un) use it (the docker group)?"
systemctl --user show-environment >/dev/null 2>&1 \
  || die "no systemd user manager for $(id -un) (systemctl --user fails): log in through a session, or loginctl enable-linger"

if [ -z "$projects_root" ]; then
  [ -r /dev/tty ] || die "--projects-root DIR is required (no terminal to ask on)"
  printf 'The directory that holds your git repos: ' > /dev/tty
  read -r projects_root < /dev/tty || die "no answer for the projects directory"
fi
# ~ typed at the prompt is not expanded by read
tilde='~'
case "$projects_root" in "$tilde") projects_root=$HOME ;; "$tilde"/*) projects_root=$HOME/${projects_root#"$tilde"/} ;; esac
[ -d "$projects_root" ] || die "$projects_root is not a directory: the directory that holds your git repos"
projects_root=$(cd "$projects_root" && pwd -P)

[ -n "$dir" ] || dir=${XDG_DATA_HOME:-$HOME/.local/share}/busyyaks
case "$dir" in /*) ;; *) die "--dir must be an absolute path (got $dir)" ;; esac
cache=${XDG_CACHE_HOME:-$HOME/.cache}/busyyaks
case "$cache" in /*) ;; *) die "XDG_CACHE_HOME is not an absolute path (got $cache)" ;; esac
# both are written into the yaks shim and the systemd units, single-quoted / unquoted
# quotes / spaces / backslash / $ break the shim and the units; % is a systemd specifier in Environment= / ExecStart=
case "$dir$cache" in *[\'\"\ \\\$%]*) die "the install dir and cache dir may not hold a quote, a space, a backslash, \$ or %: $dir · $cache" ;; esac
case "$dir$cache" in *[[:cntrl:]]*) die "the install dir and cache dir may not hold a control character" ;; esac

if [ -z "$version" ]; then
  # GitHub answers /releases/latest with a redirect to /releases/tag/<tag>
  latest=$(curl --proto =https --tlsv1.2 -fsSIL -o /dev/null -w '%{url_effective}' "$REPO/releases/latest") \
    || die "could not ask $REPO for its latest release: pass --version TAG"
  version=${latest##*/tag/}
  if [ "$version" = "$latest" ] || [ -z "$version" ]; then die "$REPO has no release yet ($latest): pass --version TAG"; fi
fi
say "busyyaks $version → $dir (projects: $projects_root)"

# 2. the source
if [ -e "$dir" ]; then
  [ -d "$dir/.git" ] || die "$dir exists and is not a busyyaks checkout: pick another --dir"
  [ -z "$(git -C "$dir" status --porcelain --untracked-files=no)" ] \
    || die "$dir has local changes (git -C $dir status): commit or drop them, then run this again"
  git -C "$dir" fetch -q --tags origin || die "git fetch in $dir failed"
  git -C "$dir" -c advice.detachedHead=false checkout -q "$version" || die "$dir has no release $version"
else
  mkdir -p "$(dirname "$dir")"
  git -c advice.detachedHead=false clone -q --branch "$version" "$REPO" "$dir" || die "git clone of $REPO at $version failed"
fi

# 3. the binaries, checked against the release's SHA256SUMS
new=$dir/libexec/.new
rm -rf "$new" && mkdir -p "$new"
for f in "busyyaks-$platform" "tmux-$platform" SHA256SUMS; do
  if [ -n "$assets" ]; then
    cp "$assets/$f" "$new/$f" || die "--assets $assets has no $f"
  else
    curl --proto =https --tlsv1.2 -fsSL -o "$new/$f" "$REPO/releases/download/$version/$f" || die "could not download $f of release $version"
  fi
done
(cd "$new" && grep -E "  (busyyaks|tmux)-$platform\$" SHA256SUMS | sha256sum -c - >/dev/null) \
  || die "a release file does not match SHA256SUMS: nothing was replaced"
[ "$(grep -cE "  (busyyaks|tmux)-$platform\$" "$new/SHA256SUMS")" = 2 ] || die "SHA256SUMS does not list both files"
chmod 755 "$new/busyyaks-$platform" "$new/tmux-$platform"
mv "$new/busyyaks-$platform" "$dir/libexec/busyyaks"
mv "$new/tmux-$platform" "$dir/libexec/tmux"
rm -rf "$new"
bin=$dir/libexec/busyyaks tmux=$dir/libexec/tmux
"$tmux" -V >/dev/null || die "$tmux does not run on this machine"

# 4. configuration
mkdir -p "$cache"
export BUSYYAKS_BIN="$bin" TEBAKO_HOME="$cache/tebako"
cd "$dir"
if [ -n "$no_sandbox" ]; then
  bin/setup --projects-root "$projects_root" --no-sandbox
else
  bin/setup --projects-root "$projects_root"
fi
# launch.tmux (config/busyyaks.yml, required): the bundled tmux, by its absolute path
awk -v t="$tmux" '/^launch:/ { l = 1 } /^[^[:space:]#]/ && !/^launch:/ { l = 0 }
  l && /^  tmux:/ { print "  tmux: " t; done = 1; next } { print } END { exit !done }' config/busyyaks.yml > config/busyyaks.yml.new \
  || { rm -f config/busyyaks.yml.new; die "config/busyyaks.yml has no launch.tmux line to set"; }
cat config/busyyaks.yml.new > config/busyyaks.yml && rm config/busyyaks.yml.new
bin/setup check

# 4b. the sandbox (config/busyyaks.yml launch.sandbox; coi unless --no-sandbox): the pinned coi, the incus-admin group,
# the Incus project, the profile, the base image, coi health — each only when its check fails; it may ask for sudo.
# Stops here when the host cannot run it: never a stack whose sessions would be refused at every launch.
# Its stdin is the terminal, never ours: `curl … | sh` makes ours the script itself (a prompt would read the script,
# and a step that asks would be refused). No terminal → /dev/null: a host already set up passes, a step that asks stops.
sandbox_not_ready="the sandbox is not ready (above): fix it and run install.sh again — or install.sh --no-sandbox on a new install (sessions on this host, as you)"
# (a subshell: a failed redirect on a special builtin ends the shell running it — here only the subshell)
if (exec < /dev/tty) 2>/dev/null; then
  BUSYYAKS_HOME="$dir" "$bin" yaks sandbox setup < /dev/tty || die "$sandbox_not_ready"
else
  BUSYYAKS_HOME="$dir" "$bin" yaks sandbox setup < /dev/null || die "$sandbox_not_ready"
fi

# 5. the stack
say "docker compose up (the image builds here: a few minutes the first time)"
docker compose up -d --build --wait web mcp scanner github notifier writer

# 6. the host programs
deploy/install-collector.sh
deploy/install-launcher.sh

# 7. the command line
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/yaks" <<SHIM
#!/bin/sh
# busyyaks's command line (written by install.sh): the binary, its install and runtime cache named; a caller's Ruby /
# Bundler variables never reach it
exec env -u RUBYOPT -u RUBYLIB -u BUNDLE_GEMFILE -u BUNDLER_SETUP -u BUNDLE_BIN_PATH -u GEM_HOME -u GEM_PATH \\
  BUSYYAKS_HOME='$dir' TEBAKO_HOME='$TEBAKO_HOME' BUSYYAKS_BIN='$bin' '$bin' yaks "\$@"
SHIM
chmod 755 "$HOME/.local/bin/yaks"

port=$(sed -n 's/^WEB_HOST_PORT=\([0-9][0-9]*\)$/\1/p' .env)
say "busyyaks $version is running: http://127.0.0.1:$port/ · the command line: ~/.local/bin/yaks (yaks doctor)"
