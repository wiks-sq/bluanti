#!/usr/bin/env bash
# Lets a mod load a square of chunks from disk and change every block of it, in the real Luanti and in bluanti. Both get a
# copy of the same world, which bluanti generates first.
# usage: reload.sh [SIDE] [SETTING=VALUE...]
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
cache=${LUANTI_REF:-$HOME/.cache/luanti-ref}
side=${1:-20}; shift || true
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
settings() { printf 'mg_name = v7\nfixed_map_seed = 1\nexplore_side = %s\n' "$side"; }
mkdir -p "$tmp/world/worldmods"
cp -r tools/reference/explore "$tmp/world/worldmods/"
printf 'gameid = minetest_game\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\n' > "$tmp/world/world.mt"
cp "$tmp/world/world.mt" "$tmp/world.mt"
echo 'load_mod_explore = true' >> "$tmp/world/world.mt"
settings > "$tmp/conf"
timeout 100 ./bin/bluanti serve "$cache/minetest_game" "$tmp/world" share "$tmp/conf" > "$tmp/log" 2>&1 || { tail "$tmp/log"; exit 1; }
rm -r "$tmp/world/worldmods/explore"; cp -r tools/reference/reload "$tmp/world/worldmods/"
{ cat "$tmp/world.mt"; echo 'load_mod_reload = true'; } > "$tmp/world/world.mt"
for name in luanti bluanti; do
  mkdir "$tmp/$name"; cp -r "$tmp/world" "$tmp/$name/"
  { settings; echo 'server_map_save_interval = 1'; for s in "$@"; do echo "${s/=/ = }"; done; } > "$tmp/$name/conf"
done
timeout 100 docker run --rm --pull never --user "$(id -u):$(id -g)" --network none -e HOME=/tmp \
  --tmpfs /luanti/mod_data:mode=1777 --tmpfs /luanti/cache:mode=1777 \
  -v "$cache/minetest_game:/luanti/games/minetest_game:ro" -v "$tmp/luanti:/out" luanti-ref:5.18.1 timeout -k 5 90 \
  ./bin/luantiserver --config /out/conf --world /out/world --gameid minetest_game --logfile /out/server.log > "$tmp/luanti/log" 2>&1 || { tail "$tmp/luanti/log"; exit 1; }
echo "Luanti   $(cat "$tmp/luanti/world/reload.txt")"
timeout 100 ./bin/bluanti serve "$cache/minetest_game" "$tmp/bluanti/world" share "$tmp/bluanti/conf" > "$tmp/bluanti/log" 2>&1 || { tail "$tmp/bluanti/log"; exit 1; }
echo "bluanti  $(cat "$tmp/bluanti/world/reload.txt")"
