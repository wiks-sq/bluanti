#!/usr/bin/env bash
# Lets a mod generate a square of chunks in the real Luanti and in bluanti, both complete servers with minetest_game.
# usage: explore.sh [SIDE] [SETTING=VALUE...]
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
cache=${LUANTI_REF:-$HOME/.cache/luanti-ref}
side=${1:-10}; shift || true
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
for name in luanti bluanti; do
  mkdir -p "$tmp/$name/world/worldmods"
  cp -r tools/reference/explore "$tmp/$name/world/worldmods/"
  printf 'gameid = minetest_game\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\nload_mod_explore = true\n' > "$tmp/$name/world/world.mt"
  { printf 'mg_name = v7\nfixed_map_seed = 1\nexplore_side = %s\n' "$side"; for s in "$@"; do echo "${s/=/ = }"; done; } > "$tmp/$name/conf"
done
begun=$(date +%s%N)
timeout 300 docker run --rm --pull never --user "$(id -u):$(id -g)" --network none -e HOME=/tmp \
  --tmpfs /luanti/mod_data:mode=1777 --tmpfs /luanti/cache:mode=1777 \
  -v "$cache/minetest_game:/luanti/games/minetest_game:ro" -v "$tmp/luanti:/out" luanti-ref:5.18.1 timeout -k 5 280 \
  ./bin/luantiserver --config /out/conf --world /out/world --gameid minetest_game --logfile /out/server.log > "$tmp/luanti/log" 2>&1 || { tail "$tmp/luanti/log"; exit 1; }
report() { # name: what the mod measured, and how long the server ran until everything was saved
  printf '%-8s %s, %d ms until the server had saved and stopped\n' "$1" "$(cat "$tmp/${1,,}/world/explore.txt")" $((($(date +%s%N) - begun) / 1000000))
}
report Luanti
begun=$(date +%s%N)
timeout 300 ./bin/bluanti serve "$cache/minetest_game" "$tmp/bluanti/world" share "$tmp/bluanti/conf" > "$tmp/bluanti/log" 2>&1 || { tail "$tmp/bluanti/log"; exit 1; }
report bluanti
