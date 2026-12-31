#!/usr/bin/env bash
# Joins the real Luanti and bluanti with the same recording client, which does the same things in both, and compares
# every message they send. usage: wire.sh OUT_DIR GAME_DIR SECONDS PLAYER_NAME [SCRIPT]
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
[[ $# -ge 4 ]] || { sed -n '2,3p' "$0"; exit 2; }
out=$(realpath -m "$1") game=$(realpath "$2") seconds=$3 player=$4 script=${5:-}
id=$(basename "$game")
container="bluanti-wire-$$"
settings='mg_name = v7
fixed_map_seed = 1
bind_address = 127.0.0.1
ipv6_server = false'

prepare() { # side, port
  rm -rf "${out:?}/$1"; mkdir -p "$out/$1/world"
  printf 'gameid = %s\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\n' "$id" > "$out/$1/world/world.mt"
  printf '%s\nport = %s\n' "$settings" "$2" > "$out/$1/conf"
}
listens() { # log file, text that says so
  local i; for i in $(seq 100); do grep -qs "$2" "$1" && return; sleep 0.1; done
  echo "no server: $1" >&2; return 1
}
join() { # side, port
  local args=("$2" "$player" "$seconds" "$out/$1/wire.jsonl")
  [[ -z $script ]] || args+=(--do "$script")
  timeout $((seconds + 20)) python3 -I tools/wire/client.py "${args[@]}"
}

reference() {
  prepare luanti 31000
  docker run --rm --name "$container" -d --pull never --user "$(id -u):$(id -g)" --network host -e HOME=/tmp \
    --tmpfs /luanti/mod_data:mode=1777 --tmpfs /luanti/cache:mode=1777 \
    -v "$game:/luanti/games/$id:ro" -v "$out/luanti:/out" luanti-ref:5.18.1 \
    timeout -k 5 $((seconds + 60)) ./bin/luantiserver --config /out/conf --world /out/world --gameid "$id" --logfile /out/log >/dev/null
  local failed=0
  { listens "$out/luanti/log" "listening on" && join luanti 31000; } || failed=1
  docker kill -s INT "$container" >/dev/null 2>&1 || true
  return $failed
}
own() {
  prepare bluanti 31001
  ./bin/bluanti serve "$game" "$out/bluanti/world" share "$out/bluanti/conf" > "$out/bluanti/log" 2>&1 &
  local pid=$! failed=0
  { listens "$out/bluanti/log" "listening on port" && join bluanti 31001; } || failed=1
  kill -TERM $pid || true
  wait $pid || { echo "bluanti did not stop cleanly"; failed=1; }
  return $failed
}

failed=0
reference & first=$!
own & second=$!
wait $first || failed=1
wait $second || failed=1
[[ $failed == 0 ]] || { echo "a recording failed, see $out/{luanti,bluanti}/log"; exit 1; }
python3 -I tools/wire/compare.py "$out/luanti/wire.jsonl" "$out/bluanti/wire.jsonl"
