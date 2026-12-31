#!/usr/bin/env bash
# Loads both test games in bluanti and compares every definition with what the real Luanti made of them.
# usage: defs.sh           compares (needs the reference dumps)
#        defs.sh reference makes those dumps with the real Luanti, ten runs per game
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
cache="${LUANTI_REF:-$HOME/.cache/luanti-ref}"
declare -A games=([minetest_game]=$cache/minetest_game [devtest]=$cache/src/games/devtest)
# Checks that run at the same time each have a port of their own.
declare -A ports=([minetest_game]=30013 [devtest]=30014)

if [[ ${1:-} == reference ]]; then
  # Ids of some nodes come out in another order in each run. With ten runs, all that vary are seen to vary.
  for name in "${!games[@]}"; do
    for run in {0..9}; do printf '%s\0%s\0' "${games[$name]}" "$cache/defs/$name-$run"; done
  done | xargs -0 -n 2 -P 4 sh -c './tools/reference/generate.sh "$1" "$2" 1 oracle_defs_only=true' sh
  exit
fi

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
one() {
  mkdir -p "$tmp/$1"
  printf 'gameid = subject\nload_mod_oracle = true\n' > "$tmp/$1/world.mt"
  printf 'oracle_defs_only = true\nfixed_map_seed = 1234567\nport = %s\n' "${ports[$1]}" > "$tmp/$1.conf"
  LUANTI_MOD_PATH=$PWD/tools/reference timeout 60 ./bin/bluanti serve "${games[$1]}" "$tmp/$1" share "$tmp/$1.conf" > "$tmp/$1.log" 2>&1 \
    || { tail -n 20 "$tmp/$1.log"; return 1; }
  local result status=0
  result=$(python3 -I tools/same_defs.py "$tmp/$1/defs.json" "$cache/defs/$1"-?/world/defs.json) || status=1
  echo "$1: $result"
  return $status
}
failed=0 jobs=()
for name in "${!games[@]}"; do one "$name" & jobs+=($!); done
for job in "${jobs[@]}"; do wait "$job" || failed=1; done
exit $failed
