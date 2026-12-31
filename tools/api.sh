#!/usr/bin/env bash
# Runs the probe mod in the real Luanti and in bluanti and compares what each call returned.
# usage: api.sh [FOLDER]   keeps both results in FOLDER
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
keep=${1:-$tmp}; mkdir -p "$keep"
for side in luanti bluanti; do
  mkdir -p "$tmp/$side/world"
  printf 'gameid = probe\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\n' > "$tmp/$side/world/world.mt"
  # Liquids stay where they are, because the two servers would move them at different times.
  printf 'mg_name = singlenode\nfixed_map_seed = 1\nliquid_loop_max = 0\nnum_emerge_threads = 1\n' > "$tmp/$side/conf"
done

luanti() {
  timeout 100 docker run --rm --pull never --user "$(id -u):$(id -g)" --network none -e HOME=/tmp \
    --tmpfs /luanti/mod_data:mode=1777 --tmpfs /luanti/cache:mode=1777 \
    -v "$PWD/tools/reference/probe:/luanti/games/probe:ro" -v "$tmp/luanti:/out" luanti-ref:5.18.1 timeout -k 5 90 \
    ./bin/luantiserver --config /out/conf --world /out/world --gameid probe --logfile /out/server.log > "$tmp/luanti/log" 2>&1
}
bluanti() {
  timeout 60 ./bin/bluanti serve tools/reference/probe "$tmp/bluanti/world" share "$tmp/bluanti/conf" > "$tmp/bluanti/log" 2>&1
}
failed=0
luanti || { echo "Luanti failed:"; tail -n 20 "$tmp/luanti/log"; failed=1; }
# Repeats the steps that Luanti took while things moved.
cp "$tmp/luanti/world/steps.txt" "$tmp/bluanti/world/" || failed=1
bluanti || { echo "bluanti failed:"; tail -n 20 "$tmp/bluanti/log"; failed=1; }
for side in luanti bluanti; do cp "$tmp/$side/log" "$keep/$side.log"; cp "$tmp/$side/world/probe.txt" "$keep/$side.txt" || failed=1; cp "$tmp/$side/world/problems.txt" "$keep/$side-problems.txt" || failed=1; done
((failed == 0)) || exit 1
python3 -I tools/same_calls.py "$keep/luanti.txt" "$keep/bluanti.txt"
