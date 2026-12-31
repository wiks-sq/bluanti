#!/usr/bin/env bash
# Runs one of the games in tools/reference that write down what the server does, in the real Luanti and in bluanti, and
# compares the two. usage: api.sh probe|nature LEAST_LINES [FOLDER]   keeps both results in FOLDER
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
game=$1 least=$2
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
keep=${3:-$tmp}; mkdir -p "$keep"
for side in luanti bluanti; do
  mkdir -p "$tmp/$side/world"
  printf 'gameid = %s\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\n' "$game" > "$tmp/$side/world/world.mt"
  cp "tools/reference/$game/settings.conf" "$tmp/$side/conf"
done

luanti() {
  timeout 100 docker run --rm --pull never --user "$(id -u):$(id -g)" --network none -e HOME=/tmp \
    --tmpfs /luanti/mod_data:mode=1777 --tmpfs /luanti/cache:mode=1777 \
    -v "$PWD/tools/reference/$game:/luanti/games/$game:ro" -v "$tmp/luanti:/out" luanti-ref:5.18.1 timeout -k 5 90 \
    ./bin/luantiserver --config /out/conf --world /out/world --gameid "$game" --logfile /out/server.log > "$tmp/luanti/log" 2>&1
}
bluanti() {
  timeout 60 ./bin/bluanti serve "tools/reference/$game" "$tmp/bluanti/world" share "$tmp/bluanti/conf" > "$tmp/bluanti/log" 2>&1
}
failed=0
luanti || { echo "Luanti failed:"; tail -n 20 "$tmp/luanti/log"; failed=1; }
# Repeats the steps that Luanti took while things moved.
cp "$tmp/luanti/world/steps.txt" "$tmp/bluanti/world/" || failed=1
bluanti || { echo "bluanti failed:"; tail -n 20 "$tmp/bluanti/log"; failed=1; }
for side in luanti bluanti; do cp "$tmp/$side/log" "$keep/$side.log"; cp "$tmp/$side/world/probe.txt" "$keep/$side.txt" || failed=1; cp "$tmp/$side/world/problems.txt" "$keep/$side-problems.txt" || failed=1; done
((failed == 0)) || exit 1
python3 -I tools/same_calls.py "$keep/luanti.txt" "$keep/bluanti.txt" "$least"
