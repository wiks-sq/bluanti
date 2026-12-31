#!/usr/bin/env bash
# Joins the real Luanti and bluanti with the same recording client, which does the same things in both, and compares
# every message they send. usage: wire.sh OUT_DIR GAME_DIR SECONDS PLAYER_NAME [SCRIPT]
#
# Both start with a copy of a world that the real Luanti generated before, because worlds depend on the order in which
# chunks are made. Afterwards the real Luanti opens the worlds that both have saved, and the client joins once more: what
# bluanti writes to disk has to mean the same to Luanti as what Luanti writes. The mod `calm` takes away active block
# modifiers, because they roll dice. EXTRA_SETTINGS adds lines to both configurations, EXTRA_MODS are more folders of
# tools/wire to load as mods. COMPARE has more arguments for compare.py. PASSWORD_AFTER is the password that the script
# gives the player. The servers listen on PORT and the one after it.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
[[ $# -ge 4 ]] || { sed -n '2,3p' "$0"; exit 2; }
out=$(realpath -m "$1") game=$(realpath "$2") seconds=$3 player=$4 script=${5:-}
id=$(basename "$game")
container="bluanti-wire-$$" port=${PORT:-31000}
settings="mg_name = v7
fixed_map_seed = 1
static_spawnpoint = (0,16,64)
bind_address = 127.0.0.1
ipv6_server = false
${EXTRA_SETTINGS:-}"

prepare() { # side, port, world to start with
  rm -rf "${out:?}/$1"; mkdir -p "$out/$1/world"
  if [[ -n ${3:-} ]]; then cp -r "$3/." "$out/$1/world/"; else
    printf 'gameid = %s\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\n' "$id" > "$out/$1/world/world.mt"
  fi
  mkdir -p "$out/$1/world/worldmods"; local mod
  for mod in calm ${EXTRA_MODS:-}; do
    cp -r "tools/wire/$mod" "$out/$1/world/worldmods/"
    grep -q "load_mod_$mod" "$out/$1/world/world.mt" || echo "load_mod_$mod = true" >> "$out/$1/world/world.mt"
  done
  printf '%s\nport = %s\n' "$settings" "$2" > "$out/$1/conf"
}
listens() { # log file, text that says so
  local i; for i in $(seq 100); do grep -qs "$2" "$1" && return; sleep 0.1; done
  echo "no server: $1" >&2; return 1
}
join() { # side, port, name, seconds, script
  local args=("$2" "$3" "$4" "$out/$1/wire.jsonl")
  [[ -z $5 ]] || args+=(--do "$5" --pace "${PACE:-1}" ${TAIL:+--tail "$TAIL"})
  [[ $1 != *-again ]] || args+=(--password "${PASSWORD_AFTER:-}")
  timeout $(($4 + 20)) python3 -I tools/wire/client.py "${args[@]}"
}

reference() { # side, port, name, seconds, script, world to start with
  prepare "$1" "$2" "${6:-}"
  docker run --rm --name "$container-$1" -d --pull never --user "$(id -u):$(id -g)" --network host -e HOME=/tmp \
    --tmpfs /luanti/mod_data:mode=1777 --tmpfs /luanti/cache:mode=1777 \
    -v "$game:/luanti/games/$id:ro" -v "$out/$1:/out" luanti-ref:5.18.1 \
    timeout -k 5 $(($4 + 60)) ./bin/luantiserver --config /out/conf --world /out/world --gameid "$id" --logfile /out/log >/dev/null
  local failed=0
  { listens "$out/$1/log" "listening on" && join "$1" "$2" "$3" "$4" "$5"; } || failed=1
  docker kill -s INT "$container-$1" >/dev/null 2>&1 || true
  # Until it has saved.
  docker wait "$container-$1" >/dev/null 2>&1 || true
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

start=$(dirname "$out")/start-$id
if [[ ! -d $start ]]; then
  echo "making the world to start with"
  reference "start" "$port" maker 40 "" || { echo "that failed, see $out/start/log"; exit 1; }
  mv "$out/start/world" "$start"
fi
failed=0
reference luanti "$port" "$player" "$seconds" "$script" "$start" & first=$!
own $((port + 1)) "$player" "$seconds" "$script" "$start" & second=$!
wait $first || failed=1
wait $second || failed=1
[[ $failed == 0 ]] || { echo "a recording failed, see $out/{luanti,bluanti}/log"; exit 1; }
different=0
for recording in "$out"/luanti/wire*.jsonl; do
  who=$(basename "$recording" .jsonl)
  [[ $who == wire ]] || echo "what ${who#wire.} was told:"
  python3 -I tools/wire/compare.py "$recording" "$out/bluanti/$who.jsonl" ${COMPARE:-} || different=1
done

echo "what both wrote down about players:"
python3 -I tools/wire/saved.py "$out/luanti/world" "$out/bluanti/world" || different=1

echo "Luanti with the world that Luanti saved, and with the one that bluanti saved:"
reference luanti-again "$port" "$player" 6 "" "$out/luanti/world" & first=$!
reference bluanti-again $((port + 1)) "$player" 6 "" "$out/bluanti/world" & second=$!
wait $first || failed=1
wait $second || failed=1
[[ $failed == 0 ]] || { echo "Luanti failed, see $out/{luanti,bluanti}-again/log"; exit 1; }
python3 -I tools/wire/compare.py "$out/luanti-again/wire.jsonl" "$out/bluanti-again/wire.jsonl" ${TAIL:+--saved-apart} || different=1
exit $different
