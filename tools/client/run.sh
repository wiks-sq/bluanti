#!/usr/bin/env bash
# Lets the official Luanti client join bluanti on a screen that nobody sees, walk, dig, place and open its inventory.
# Fails when the client or the server complains, or when the server did not see all of it. Pictures go to OUT_DIR.
# usage: run.sh OUT_DIR GAME_DIR
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
[[ $# == 2 ]] || { sed -n '4p' "$0"; exit 2; }
out=$(realpath -m "$1") game=$(realpath "$2") port=31005
start=$(dirname "$out")/start-$(basename "$game")
[[ -d $start ]] || { echo "no world to start with: run ./dev wire first"; exit 1; }
rm -rf "$out"; mkdir -p "$out/world" "$out/client"
cp -r "$start/." "$out/world/"
cp tools/client/{client.conf,visit.sh} "$out/client/"
printf '%s\n' "mg_name = v7" "fixed_map_seed = 1" "static_spawnpoint = (0,16,64)" "bind_address = 127.0.0.1" \
  "ipv6_server = false" "port = $port" "default_privs = interact, shout, give" "time_speed = 0" > "$out/conf"
# The client writes next to its shaders.
docker run --rm --pull never --user "$(id -u):$(id -g)" -v "$out/client:/out" luanti-ref:5.18.1 cp -r /luanti/client /out/home

./bin/bluanti serve "$game" "$out/world" share "$out/conf" > "$out/server.log" 2>&1 & server=$!
failed=0
for _ in $(seq 100); do grep -q "listening on port" "$out/server.log" && break; sleep 0.1; done
timeout 100 docker run --rm --name "bluanti-client-$$" --pull never --user "$(id -u):$(id -g)" --network host \
  --tmpfs /luanti/mod_data:mode=1777 --tmpfs /luanti/cache:mode=1777 -v "$out/client/home:/luanti/client" -v "$out/client:/out" \
  luanti-ref:5.18.1 bash /out/visit.sh $port || { echo "the client did not end well"; failed=1; }
kill -TERM $server || true
wait $server || { echo "the server did not end well"; failed=1; }

if grep -E "ERROR|WARNING" "$out/server.log" "$out/client/client.log"; then failed=1; fi
for what in "visitor .* joins game" "visitor digs default:dry_dirt_with_dry_grass" "visitor digs default:stone" \
  "visitor places node default:cobble" "visitor leaves game"; do
  grep -q "$what" "$out/server.log" || { echo "did not happen: $what"; failed=1; }
done
# A picture of one colour means that nothing was drawn.
for shot in joined items walked dug placed inventory; do
  [[ $(stat -c %s "$out/client/$shot.png") -gt 100000 ]] || { echo "empty picture: $shot"; failed=1; }
done
echo "pictures in $out/client"
[[ $failed == 0 ]] && echo "client: ok"
exit $failed
