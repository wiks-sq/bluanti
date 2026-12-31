#!/usr/bin/env bash
# Compares one world. usage: parity.sh WORLD_DIR SEED
# Chests placed by minetest_game's dungeon loot mod are Lua's work, not the generator's, so they do not count.
set -uo pipefail
name=$(basename "$(dirname "$1")")
out=$(./bin/bluanti parity "$1" "$2" 2>&1)
status=$?
if [[ $status -ne 0 ]]; then
  # Up to 12 differences are listed; accept only when each is such a chest and none is left unlisted.
  listed=$(grep -c '^  (' <<<"$out")
  chests=$(grep -cE '^  \(.*want default:chest [0-9]+ [0-9]+, got air 0 0$' <<<"$out")
  wrong=$(sed -nE '1s/.*wrong nodes ([0-9]+), light 0, .*/\1/p' <<<"$out")
  missing=$(sed -nE '1s/.*: ([0-9]+) missing.*/\1/p' <<<"$out")
  spawns=$(sed -nE '1s/.*, ([0-9]+) of [0-9]+ spawn heights wrong.*/\1/p' <<<"$out")
  if [[ $listed -gt 0 && $listed -eq $chests && ${wrong:-x} == "$chests" && ${missing:-x} == 0 && ${spawns:-x} == 0 ]]; then status=0; fi
fi
echo "$name: $([[ $status -eq 0 ]] && echo ok || echo DIFFERENT) $(head -1 <<<"$out")"
[[ $status -eq 0 ]] || sed -n '2,$p' <<<"$out"
exit $status
