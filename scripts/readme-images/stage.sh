# shellcheck shell=bash
# Sourced by scripts/readme-images/build and scripts/readme-images/gifs: the demo stage of a workdir (demo-stack up)
# seeded once, its values (web, mcp, card, dialog, readme_card) and the private-term check. The caller sets
# `here` (this dir), `repo` (the checkout) and `w` (the workdir), and runs with `set -euo pipefail`. Messages name the
# caller: ${0##*/}.

NODE=node:26-bookworm-slim   # the Dockerfile's frontend stage
IFS=: read -r -a lists <<< "${PRIVATE_TERMS:?term list files, colon-separated (one term per line, # comments), or /dev/null for none}"
for l in "${lists[@]}"; do [ -f "$l" ] && [ -r "$l" ] || [ "$l" = /dev/null ] || { echo "${0##*/}: term list $l is not readable" >&2; exit 1; }; done

env_of() {
  local v
  v=$(grep "^$1=" "$w/.env" | cut -d= -f2-) || true
  [ -n "$v" ] || { echo "${0##*/}: $1 is not set in $w/.env (was the workdir made by demo-stack up?)" >&2; exit 1; }
  printf '%s\n' "$v"
}
web="http://127.0.0.1:$(env_of WEB_HOST_PORT)"
mcp="http://127.0.0.1:$(env_of MCP_HOST_PORT)/mcp"
MCP_BOARD_TOKEN=$(env_of MCP_BOARD_TOKEN)
export MCP_BOARD_TOKEN   # handed to the seed containers by name, never on a command line

# The sessions seed.js Launches (bin/launcher names them: by_<slug>_<type>[_n]) and the Claude Code screen each draws
# (scripts/readme-images/screens/<kind>.txt). Written BEFORE seeding: the stand-in agent exits and the collector refuses
# a snapshot when a session has no screen, so every launched session must have one when it starts.
SESSIONS=(
  "by_acme_storefront_teamlead idle"
  "by_acme_storefront_worker thinking"
  "by_acme_storefront_worker_1 tool"
  "by_acme_storefront_team permission"
)
# the busyyaks board's sessions (seed-busyyaks.js), on a stage made from a dump
dumped=""
[ -e "$w/dump" ] && dumped=$(cat "$w/dump")
# (the operator's ask: two need you — the lead's question, the sub team's dialog —, five working, each phase its own
# screen, two idle (the lead's question puts it under Needs you); seed-busyyaks.js launches them in this order)
BUSYYAKS_SESSIONS=(
  "by_busyyaks_teamlead idle"
  "by_busyyaks_worker thinking"
  "by_busyyaks_worker_1 tool"
  "by_busyyaks_team permission"
  "by_busyyaks_worker_2 writing"
  "by_busyyaks_worker_3 subagents"
  "by_busyyaks_worker_4 working"
  "by_busyyaks_worker_5 idle"
  "by_busyyaks_worker_6 idle"
)
[ -n "$dumped" ] && SESSIONS+=("${BUSYYAKS_SESSIONS[@]}")
for pair in "${SESSIONS[@]}"; do
  read -r session kind <<< "$pair"
  [ -r "$here/screens/$kind.txt" ] || { echo "${0##*/}: no screen $kind for $session" >&2; exit 1; }
  printf '%s\n' "$kind" > "$w/collector/kinds/$session"
  cp "$here/screens/$kind.txt" "$w/collector/screens/$session"
done

# the demo's GitHub account, one place: seed-github.rb connects it (Settings → Git hosts' row), load-dump.rb's merged PRs
# are its
demo_login=dev-example
dc() { docker compose -p readme-demo --project-directory "$w" --env-file "$w/.env" -f "$repo/docker-compose.yml" -f "$w/override.yml" "$@"; }
# the dump first: its cards keep their ids (the README opens its card by id), the seeded ones come after
if [ -n "$dumped" ] && [ ! -e "$w/loaded" ]; then
  dc exec -T -e DUMP_DIR=/dump -e DEMO_GITHUB_LOGIN="$demo_login" web bundle exec ruby -I lib - load < "$here/load-dump.rb"
  touch "$w/loaded"
fi
if [ ! -e "$w/seeded" ]; then
  docker run --rm --network host -e WEB="$web" -e MCP="$mcp" -e MCP_BOARD_TOKEN \
    -v "$here:/s:ro" -v "$repo/vendor/agents_kanban/fixtures/boards:/boards:ro" "$NODE" node /s/seed.js > "$w/seeded.tmp"
  dc exec -T -e DEMO_GITHUB_LOGIN="$demo_login" web bundle exec ruby -I lib - < "$here/seed-github.rb"
  mv "$w/seeded.tmp" "$w/seeded"
fi
readme_card=""
if [ -n "$dumped" ]; then
  readme_card=$(cat "$dumped/card")
  [[ "$readme_card" =~ ^[1-9][0-9]*$ ]] || { echo "${0##*/}: $dumped/card holds no card id" >&2; exit 1; }
  if [ ! -e "$w/seeded-busyyaks" ]; then
    docker run --rm --network host -e WEB="$web" -e MCP="$mcp" -e MCP_BOARD_TOKEN -e CARD="$readme_card" \
      -v "$here:/s:ro" "$NODE" node /s/seed-busyyaks.js > "$w/seeded-busyyaks.tmp"
    mv "$w/seeded-busyyaks.tmp" "$w/seeded-busyyaks"
  fi
fi
card=$(sed -nE 's/.*"card":([0-9]+).*/\1/p' "$w/seeded")
[ -n "$card" ] || { echo "${0##*/}: no card id in $w/seeded" >&2; exit 1; }
# the sessions Launch started are exactly the ones above (a name the launcher chose otherwise has no screen)
launched=$(cat "$w/seeded" ${dumped:+"$w/seeded-busyyaks"} | sed -nE 's/.*"sessions":\[([^]]*)\].*/\1/p' | tr ',' '\n' | tr -d '"' | sort)
expected=$(printf '%s\n' "${SESSIONS[@]}" | cut -d' ' -f1 | sort)
[ "$launched" = "$expected" ] ||
  { printf '%s: seed.js launched [%s], the screens are for [%s]\n' "${0##*/}" "$launched" "$expected" | tr '\n' ' ' >&2; exit 1; }

# the board turns a session's permission dialog into a question on its card once the dialog has stayed on screen
# (config/kanban.yml session_dialogs.settle_seconds) — the images show it asked, so wait for it
for seeded in "$w/seeded" ${dumped:+"$w/seeded-busyyaks"}; do
  dialog=$(sed -nE 's/.*"dialog":([0-9]+).*/\1/p' "$seeded")
  [ -n "$dialog" ] || { echo "${0##*/}: no dialog card id in $seeded" >&2; exit 1; }
  asked() { curl -fsS "$web/api/cards/$dialog" | grep -q '"question":"[^"]'; }
  for _ in $(seq 1 60); do asked && break; sleep 2; done
  asked || { echo "${0##*/}: the permission dialog on card $dialog never became a question" >&2; exit 1; }
done
# the dump's PR states as GitHub answered them, read now (the stage runs no poller; the board shows a recent read only)
[ -z "$dumped" ] || dc exec -T -e DUMP_DIR=/dump web bundle exec ruby -I lib - touch < "$here/load-dump.rb"

# no private term in the given files (the caller's captures), in these scripts or in the README SVGs; the file is named,
# never the term. Each list is read by itself, its last line too without a newline; a file grep cannot read fails it.
check_terms() {
  local found=0 list t rc
  for list in "${lists[@]}"; do
    while IFS= read -r t || [ -n "$t" ]; do
      case $t in '' | '#'*) continue ;; esac
      rc=0
      grep -r -i -F -l -- "$t" "$@" "$here" || rc=$?
      case $rc in
        0) found=1 ;;
        1) ;;
        *) echo "${0##*/}: the term check could not read its files (grep exit $rc)" >&2; return 1 ;;
      esac
    done < "$list"
  done
  [ "$found" = 0 ] || { echo "${0##*/}: a private term is in the files above; docs/images/ left as they were" >&2; return 1; }
}
