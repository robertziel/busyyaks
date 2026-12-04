# Sourced by deploy/install-launcher.sh and deploy/install-collector.sh (card 777): how a host program runs.
#   BUSYYAKS_BIN unset  the checkout's Ruby: `ruby bin/<program>` (Ruby 3.2+ on the host)
#   BUSYYAKS_BIN set    the packaged binary install.sh put beside the checkout (`busyyaks <program>`), with its runtime
#                       cache TEBAKO_HOME (required with it) — no Ruby on the host
# Defines prog <program> [args] (a run now, with the unit's environment), unit_path, render_unit.
# shellcheck shell=bash
: "${dir:?deploy/host-program.sh: the sourcing script sets dir (the install) first}"
# the host programs are stdlib only, the binary carries its own Ruby: a caller's Ruby / Bundler variables (`bundle exec`
# sets RUBYOPT and BUNDLER_SETUP, which RubyGems requires at boot) reach no Ruby this installer runs, nor the binary
unset RUBYOPT RUBYLIB BUNDLE_GEMFILE BUNDLER_SETUP BUNDLE_BIN_PATH GEM_HOME GEM_PATH
if [ -n "${BUSYYAKS_BIN:-}" ]; then
  case "$BUSYYAKS_BIN" in /*) ;; *) echo "BUSYYAKS_BIN must be an absolute path (got $BUSYYAKS_BIN)" >&2; exit 1 ;; esac
  [ -x "$BUSYYAKS_BIN" ] && [ -f "$BUSYYAKS_BIN" ] || { echo "BUSYYAKS_BIN $BUSYYAKS_BIN is not an executable file" >&2; exit 1; }
  case "${TEBAKO_HOME:-}" in
    /*) ;;
    *) echo "TEBAKO_HOME must be an absolute path with BUSYYAKS_BIN (the binary's runtime cache; got '${TEBAKO_HOME:-}')" >&2; exit 1 ;;
  esac
  program_cmd=$BUSYYAKS_BIN program_path=$(dirname "$BUSYYAKS_BIN")
  unit_env="Environment=BUSYYAKS_HOME=$dir
Environment=TEBAKO_HOME=$TEBAKO_HOME
Environment=BUSYYAKS_BIN=$BUSYYAKS_BIN"
  prog() { BUSYYAKS_HOME="$dir" TEBAKO_HOME="$TEBAKO_HOME" "$BUSYYAKS_BIN" "$@"; }
else
  command -v ruby >/dev/null || { echo "ruby not on PATH: the host programs need Ruby 3.2+ (or install.sh's packaged binary)" >&2; exit 1; }
  # README § Requirements: Ruby 3.2+ (Busyyaks::CLI::MIN_RUBY, the oldest the host tests run on)
  ruby -e 'exit(Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("3.2"))' \
    || { echo "ruby $(ruby -e 'print RUBY_VERSION') is older than 3.2: the host programs need Ruby 3.2+" >&2; exit 1; }
  ruby=$(command -v ruby)
  program_cmd="$ruby $dir/bin/" program_path=$(dirname "$ruby") unit_env=
  prog() { local p=$1; shift; ruby "$dir/bin/$p" "$@"; }
fi
# a unit's PATH: <first> (the agent CLI's dir, or empty), the host's tmux when one is on PATH (launch.tmux "tmux" is
# looked up there; install.sh names its bundled tmux by its absolute path), Ruby's / the binary's dir, the system dirs
unit_path() {
  local p="$program_path:/usr/local/bin:/usr/bin:/bin"
  if command -v tmux >/dev/null; then p="$(dirname "$(command -v tmux)"):$p"; fi
  if [ -n "$1" ]; then p="$1:$p"; fi
  printf '%s' "$p"
}
# a unit's ExecStart for <program>
exec_start() { if [ -n "${BUSYYAKS_BIN:-}" ]; then printf '%s %s' "$program_cmd" "$1"; else printf '%s%s' "$program_cmd" "$1"; fi; }
# the unit template rendered: __DIR__, __EXEC__, __PATH__ replaced, the __ENV__ line → unit_env (none: dropped)
render_unit() {
  # literal replacement (index/substr, never gsub: a & or \ in a path would be read as gsub syntax)
  UNIT_DIR=$dir UNIT_EXEC=$(exec_start "$2") UNIT_PATH=$3 UNIT_ENV=$unit_env awk '
    function rep(s, k, v,   i, o) { o = ""; while ((i = index(s, k)) > 0) { o = o substr(s, 1, i - 1) v; s = substr(s, i + length(k)) } return o s }
    $0 == "__ENV__" { if (ENVIRON["UNIT_ENV"] != "") print ENVIRON["UNIT_ENV"]; next }
    { print rep(rep(rep($0, "__DIR__", ENVIRON["UNIT_DIR"]), "__EXEC__", ENVIRON["UNIT_EXEC"]), "__PATH__", ENVIRON["UNIT_PATH"]) }
  ' "$1"
}
