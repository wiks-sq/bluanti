#!/bin/bash
# Lets bluanti rewrite copies of the reference worlds, then compares them with the originals.
set -euo pipefail
cd "$(dirname "$0")/.."
ref=${LUANTI_REF:-$HOME/.cache/luanti-ref}/out
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
one() {
  cp -r "$ref/$1/world" "$tmp/$1"
  timeout 60 ./bin/bluanti resave "$tmp/$1"
  python3 -I tools/same_world.py "$ref/$1/world" "$tmp/$1"
}
jobs=()
for w in mtg-surface mtg-far mtg-deep dev-surface; do
  one "$w" >"$tmp/$w.log" 2>&1 &
  jobs+=("$!:$w")
done
bad=0
for j in "${jobs[@]}"; do
  wait "${j%%:*}" || { bad=1; echo "FAILED ${j#*:}"; }
  sed "s/^/${j#*:}: /" "$tmp/${j#*:}.log"
done
exit $bad
