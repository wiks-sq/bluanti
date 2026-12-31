#!/usr/bin/env bash
# What the official client does, inside of the container. usage: visit.sh PORT
set -euo pipefail
cd /luanti
export HOME=/tmp SDL_VIDEODRIVER=x11 LIBGL_ALWAYS_SOFTWARE=1 ALSOFT_DRIVERS=null DISPLAY=:7
Xvfb :7 -screen 0 1024x640x24 >/out/xvfb.log 2>&1 &
sleep 1
./bin/luanti --config /out/client.conf --go --address 127.0.0.1 --port "$1" --name visitor --password "" \
  --logfile /out/client.log > /out/stdout.log 2>&1 &
client=$!
shot() { import -window root "/out/$1.png"; }
say() { xdotool key t; sleep 0.7; xdotool type --delay 40 "$1"; xdotool key Return; sleep 1; }

sleep 12; shot joined
xdotool mousemove 512 320; sleep 0.5
say "/giveme default:pick_steel"
say "/giveme default:cobble 20"
shot items
xdotool keydown w; sleep 1.5; xdotool keyup w; sleep 0.5; shot walked
for _ in $(seq 12); do xdotool mousemove_relative -- 0 30; sleep 0.05; done
sleep 0.5; xdotool mousedown 1; sleep 2.5; xdotool mouseup 1; sleep 0.5; shot dug
xdotool key 2; sleep 0.3
for _ in 1 2; do xdotool click 3; sleep 0.8; done
shot placed
xdotool key i; sleep 1.5; shot inventory
xdotool key Escape; sleep 0.5
kill $client
wait $client
