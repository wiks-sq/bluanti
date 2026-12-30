#!/usr/bin/env bash
# Generates a world with the real Luanti. usage: generate.sh GAME_DIR OUT_DIR THREADS [SETTING=VALUE...]
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
game=$(realpath "$1"); out=$2; threads=$3; shift 3
mkdir -p "$out/world"; out=$(realpath "$out")
{ echo "mg_name = v7"; echo "fixed_map_seed = 1234567"; echo "num_emerge_threads = $threads"; echo "liquid_loop_max = 0"
  for s in "$@"; do echo "${s%%=*} = ${s#*=}"; done; } > "$out/minetest.conf"
printf 'gameid = subject\nload_mod_oracle = true\n' > "$out/world/world.mt"
docker run --rm --pull never --user "$(id -u):$(id -g)" --network none -e HOME=/tmp --tmpfs /luanti/mod_data:mode=1777 --tmpfs /luanti/cache:mode=1777 \
  -v "$game:/luanti/games/subject:ro" -v "$here/oracle:/luanti/mods/oracle:ro" -v "$out:/out" \
  "luanti-ref:${LUANTI_TAG:-5.18.1}" timeout 300 ./bin/luantiserver --config /out/minetest.conf --world /out/world --gameid subject --logfile /out/server.log > "$out/stdout.log" 2>&1 \
  || { tail -20 "$out/stdout.log"; exit 1; }
[[ ! -f $out/world/timing.txt ]] || cat "$out/world/timing.txt"
