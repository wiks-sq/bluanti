#!/usr/bin/env bash
# Builds bin/bluanti for what servers spend their time on. The first build counts what runs while it generates land with
# every generator, loads and saves it, does what the test games ask for and serves a crowd. The second build uses these
# counts. usage: tune.sh   Needs llvm-profdata of the same version as clang, and what `./dev reference` fetches.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
cache=${LUANTI_REF:-$HOME/.cache/luanti-ref} port=${PORT:-31500} players=60
tmp=$(mktemp -d); pid=
trap '[[ -z $pid ]] || kill -TERM $pid 2>/dev/null || true; rm -rf "$tmp"' EXIT
merge=llvm-profdata-$(clang -dumpversion | cut -d. -f1)
command -v "$merge" >/dev/null || merge=llvm-profdata
command -v "$merge" >/dev/null || { echo "tune: llvm-profdata is missing (package llvm)" >&2; exit 1; }

mkdir "$tmp/counts"
echo "building a program that counts"
blood build bluanti.main --lto thin --pgo generate="$tmp/counts" -o "$tmp/counting" > "$tmp/build" 2>&1 || { cat "$tmp/build"; exit 1; }
echo "letting it work"
export LLVM_PROFILE_FILE=$tmp/counts/%p-%m.profraw

# FOLDER GAME SECONDS: runs a server until it stops by itself.
serve() { timeout "$3" "$tmp/counting" serve "$2" "$tmp/$1/world" share "$tmp/$1/conf" > "$tmp/$1/log" 2>&1 || { echo "tune: $1 failed"; tail "$tmp/$1/log"; exit 1; } >&2; }
world() { # FOLDER GAMEID MOD
  mkdir -p "$tmp/$1/world/worldmods"
  printf 'gameid = %s\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\n' "$2" > "$tmp/$1/world/world.mt"
  [[ -z ${3:-} ]] || { cp -r "tools/reference/$3" "$tmp/$1/world/worldmods/"; echo "load_mod_$3 = true" >> "$tmp/$1/world/world.mt"; }
}
for generator in v7 v5 v6 flat carpathian valleys fractal; do
  world $generator minetest_game explore
  printf 'mg_name = %s\nfixed_map_seed = 1\nexplore_side = 4\nserver_map_save_interval = 1\n' $generator > "$tmp/$generator/conf"
  serve $generator "$cache/minetest_game" 60
done
mv "$tmp/v7/world/worldmods/explore" "$tmp/"; world v7 minetest_game reload
serve v7 "$cache/minetest_game" 60
for game in probe nature; do
  world $game $game; cp "tools/reference/$game/settings.conf" "$tmp/$game/conf"
  serve $game "tools/reference/$game" 100
done

mkdir "$tmp/crowd"; cp -r "$cache/start-load" "$tmp/crowd/world"; cp -r tools/load/tally "$tmp/crowd/world/worldmods/"
printf 'mg_name = v7\nfixed_map_seed = 1\nstatic_spawnpoint = (0,16,64)\nbind_address = 127.0.0.1\nport = %s\nmax_users = 100\nmax_block_generate_distance = 0\n' "$port" > "$tmp/crowd/conf"
"$tmp/counting" serve "$cache/minetest_game" "$tmp/crowd/world" share "$tmp/crowd/conf" > "$tmp/crowd/log" 2>&1 & pid=$!
for _ in $(seq 200); do grep -qs "listening on port" "$tmp/crowd/log" && break; sleep 0.1; done
python3 tools/load/crowd.py "$port" $players "/proc/$pid/stat" "$tmp/crowd.json" --window 10 --rate 20 > "$tmp/said" || { cat "$tmp/said"; tail "$tmp/crowd/log"; exit 1; }
kill -TERM $pid; wait $pid; pid=

unset LLVM_PROFILE_FILE
"$merge" merge -o "$tmp/counts.profdata" "$tmp"/counts/*.profraw
echo "building again"
mkdir -p bin; blood build bluanti.main --lto thin --pgo use="$tmp/counts.profdata" -o bin/bluanti
