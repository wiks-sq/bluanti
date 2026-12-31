#!/usr/bin/env bash
# Joins the real Luanti and bluanti with the same recording client, which does the same things in both, and compares
# every message they send. usage: wire.sh OUT_DIR GAME_DIR SECONDS PLAYER_NAME [SCRIPT]
#
# Both start with a copy of a world that the real Luanti generated before, because worlds depend on the order in which
# chunks are made. Active block modifiers are off: they roll dice. EXTRA_SETTINGS adds lines to both configurations.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
[[ $# -ge 4 ]] || { sed -n '2,3p' "$0"; exit 2; }
out=$(realpath -m "$1") game=$(realpath "$2") seconds=$3 player=$4 script=${5:-}
id=$(basename "$game")
container="bluanti-wire-$$"
settings="mg_name = v7
fixed_map_seed = 1
static_spawnpoint = (0,16,64)
bind_address = 127.0.0.1
ipv6_server = false
abm_interval = 1000000
${EXTRA_SETTINGS:-}"

prepare() { # side, port, world to start with
  rm -rf "${out:?}/$1"; mkdir -p "$out/$1/world"
  if [[ -n ${3:-} ]]; then cp -r "$3/." "$out/$1/world/"; else
    printf 'gameid = %s\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\n' "$id" > "$out/$1/world/world.mt"
  fi
  printf '%s\nport = %s\n' "$settings" "$2" > "$out/$1/conf"
}
listens() { # log file, text that says so
  local i; for i in $(seq 100); do grep -qs "$2" "$1" && return; sleep 0.1; done
  echo "no server: $1" >&2; return 1
}
join() { # side, port, name, seconds, script
  local args=("$2" "$3" "$4" "$out/$1/wire.jsonl")
  [[ -z $5 ]] || args+=(--do "$5")
  timeout $(($4 + 20)) python3 -I tools/wire/client.py "${args[@]}"
}

reference() { # side, port, name, seconds, script, world to start with
  prepare "$1" "$2" "${6:-}"
  docker run --rm --name "$container" -d --pull never --user "$(id -u):$(id -g)" --network host -e HOME=/tmp \
    --tmpfs /luanti/mod_data:mode=1777 --tmpfs /luanti/cache:mode=1777 \
    -v "$game:/luanti/games/$id:ro" -v "$out/$1:/out" luanti-ref:5.18.1 \
    timeout -k 5 $(($4 + 60)) ./bin/luantiserver --config /out/conf --world /out/world --gameid "$id" --logfile /out/log >/dev/null
  local failed=0
  { listens "$out/$1/log" "listening on" && join "$1" "$2" "$3" "$4" "$5"; } || failed=1
  docker kill -s INT "$container" >/dev/null 2>&1 || true
  # Until it has saved.
  docker wait "$container" >/dev/null 2>&1 || true
  return $failed
}
own() { # port, name, seconds, script, world to start with
  prepare bluanti "$1" "$5"
  ./bin/bluanti serve "$game" "$out/bluanti/world" share "$out/bluanti/conf" > "$out/bluanti/log" 2>&1 &
  local pid=$! failed=0
  { listens "$out/bluanti/log" "listening on port" && join bluanti "$1" "$2" "$3" "$4"; } || failed=1
  kill -TERM $pid || true
  wait $pid || { echo "bluanti did not stop cleanly"; failed=1; }
  return $failed
}

start=$out/start-$id
if [[ ! -d $start ]]; then
  echo "making the world to start with"
  reference "start" 31000 maker 40 "" || { echo "that failed, see $out/start/log"; exit 1; }
  mv "$out/start/world" "$start"
fi
failed=0
reference luanti 31000 "$player" "$seconds" "$script" "$start" & first=$!
own 31001 "$player" "$seconds" "$script" "$start" & second=$!
wait $first || failed=1
wait $second || failed=1
[[ $failed == 0 ]] || { echo "a recording failed, see $out/{luanti,bluanti}/log"; exit 1; }
python3 -I tools/wire/compare.py "$out/luanti/wire.jsonl" "$out/bluanti/wire.jsonl"
