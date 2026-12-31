#!/usr/bin/env bash
# Lets the same crowd of test clients play on the real Luanti and on bluanti, one after the other, with the same world.
# usage: run.sh PLAYERS... (EXTRA_SETTINGS adds lines to both configurations, RATE is how many join each second)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
cache=${LUANTI_REF:-$HOME/.cache/luanti-ref} game=$cache/minetest_game out=$cache/load
container="bluanti-load-$$"
settings="mg_name = v7
fixed_map_seed = 1
static_spawnpoint = (0,16,64)
bind_address = 127.0.0.1
ipv6_server = false
port = 31010
max_users = 1000
num_emerge_threads = 0
max_block_generate_distance = 0
anticheat_flags = digging,interaction
${EXTRA_SETTINGS:-}"

luanti() { # folder with conf and world
  docker run --rm --name "$container" -d --pull never --user "$(id -u):$(id -g)" --network host -e HOME=/tmp \
    --tmpfs /luanti/mod_data:mode=1777 --tmpfs /luanti/cache:mode=1777 \
    -v "$game:/luanti/games/minetest_game:ro" -v "$1:/out" luanti-ref:5.18.1 \
    timeout -k 5 280 ./bin/luantiserver --config /out/conf --world /out/world --gameid minetest_game --logfile /out/log >/dev/null
}
listens() { local i; for i in $(seq 200); do grep -qs "$2" "$1" && return; sleep 0.1; done; echo "no server: $1" >&2; return 1; }

start=$cache/start-load
if [[ ! -d $start ]]; then
  echo "making the world to start with"
  rm -rf "$out/make"; mkdir -p "$out/make/world/worldmods"
  cp -r tools/load/tally "$out/make/world/worldmods/"
  printf 'gameid = minetest_game\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\nload_mod_tally = true\n' > "$out/make/world/world.mt"
  printf '%s\ntally_make = true\n' "$settings" > "$out/make/conf"
  luanti "$out/make"; docker wait "$container" >/dev/null
  mv "$out/make/world" "$start"
fi

for players in "$@"; do
  for side in luanti bluanti; do
    here=$out/$side-$players
    rm -rf "$here"; mkdir -p "$here"; cp -r "$start" "$here/world"
    cp -r tools/load/tally "$here/world/worldmods/"
    echo "$settings" > "$here/conf"
    if [[ $side == luanti ]]; then
      luanti "$here"; listens "$here/log" "listening on"
      cpu=/sys/fs/cgroup/system.slice/docker-$(docker inspect -f '{{.Id}}' "$container").scope/cpu.stat
      memory() { awk '/^VmHWM/{print $2}' "/proc/$(pgrep -f 'luantiserver --config /out/conf' | tail -1)/status"; }
    else
      ./bin/bluanti serve "$game" "$here/world" share "$here/conf" > "$here/log" 2>&1 & pid=$!
      listens "$here/log" "listening on port"
      cpu=/proc/$pid/stat
      memory() { awk '/^VmHWM/{print $2}' "/proc/$pid/status"; }
    fi
    failed=0
    python3 tools/load/crowd.py 31010 "$players" "$cpu" "$here/crowd.json" --rate "${RATE:-10}" || failed=1
    memory > "$here/memory"
    if [[ $side == luanti ]]; then docker kill -s INT "$container" >/dev/null; docker wait "$container" >/dev/null 2>&1 || true
    else kill -TERM $pid; wait $pid || failed=1; fi
    [[ $failed == 0 ]] || { echo "$side with $players players failed, see $here/log"; exit 1; }
    python3 -I - "$side" "$here" <<'PY'
import json, sys
side, here = sys.argv[1:]
c = json.load(open(f"{here}/crowd.json"))
steps = sorted(int(v) / 1000 for v in open(f"{here}/world/window.txt").read().split())
print(f"{side:8} {c['players']:4} players: {c['cpu_window']:6.3f} cores busy, steps {sum(steps) / len(steps):5.1f} ms, worst {steps[-1]:6.1f}; "
      f"{c['blocks_per_second']:6.0f} blocks/s, {c['again_per_second']:.0f} of them again, {c['mb_per_second']:5.2f} MB/s; join {c['join_mean']:.2f} s, worst {c['join_worst']:.2f}, "
      f"{c['blocks_after_5s']:.0f} blocks after 5 s, {c['cpu_joining']:.1f} s of processor for joining, {int(open(f'{here}/memory').read()) // 1024} MB")
PY
  done
done
