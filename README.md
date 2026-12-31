# bluanti

[Luanti](https://www.luanti.org) (formerly Minetest) rebuilt in [Blood](https://github.com/anomalyco/blood), for speed.
The goal is a server that official Luanti 5.18 clients can join and that runs existing games, at ten times the speed.

**Status: early.** The world generator is done, games load, and their Lua code runs. The network code is new: a test client
plays in it as in Luanti, and the official client joins, walks, digs, places and crafts, but nobody has played on it for
hours yet. See [PROGRESS.md](PROGRESS.md).

## What works

- **All map generators: v7 (with floatlands), v6, v5, flat, carpathian, valleys, fractal and singlenode**, identical to
  Luanti 5.18.1 node for node, including light and rotation: terrain, mountains, rivers, biomes, tunnels, caverns, caves,
  flowing mud, all six ore types, dungeons, decorations, schematics, trees, dust, lighting.
- They are checked on 301 map chunks in sixteen worlds, with the registered content of minetest_game and devtest. The only
  differences are chests that minetest_game's Lua code adds afterwards.
- **World files**: reads and writes `map.sqlite` with block format 29. All 7,207 blocks of the four reference worlds
  hold the same bytes after bluanti rewrites them, read back with the standard SQLite and zstd libraries. Older block
  formats are refused.
- **Lua mods load.** Blood hosts LuaJIT, runs Luanti's own `builtin` and every mod of minetest_game and devtest. Their
  nodes, biomes, ores, decorations and aliases (43,589 values) come out the same as in Luanti. So do the results of
  40,699 calls, most of them random: items, inventories, crafting, nodes and light, metadata, timers, entities and
  collisions, raycasts, path finding, VoxelManip, schematics, async jobs, scripts of the map generator and more.
- **Mod security** is always on: mods reach files in their world and nothing else, no bytecode, no `ffi`. Mods that ask
  for an insecure environment or HTTP do not get it.
- **What nodes do by themselves**: flowing liquids, active and loading block modifiers, falling nodes. In 12 random
  landscapes every round of flowing changes the same nodes in the same order as in Luanti, floods and mods that interfere
  included, and falling nodes are in the same places in every step.
- **Network**: Luanti's reliable UDP protocol, SRP logins, definitions, media and blocks. A test client gets the same
  from both servers, starting from a world that Luanti saved: it joins, digs, places, fills a chest, cooks, crafts, opens
  a door, writes a sign, pours water, drops items, eats, dies, and tries what is not allowed. Afterwards the real Luanti
  opens the worlds that both have saved, and they are the same to it. Where moving objects are on the way is not
  compared here. In a second play two players fight, die, trade blows with an entity, ride it, talk on mod channels,
  change a password, are kicked and come back, while a mod sends particles, sounds, skies, HUDs, files and forms; each
  player hears the same from both servers. The server listens on 127.0.0.1 unless `bind_address` says otherwise, and
  accepts protocol 54 only, which is that of 5.18.

## Speed

Time per map chunk (80×80×80 nodes) in the generator itself, one thread each, same chunks, on a Ryzen 7 2700.
Both sides show the best of several runs. Luanti is 5.18.1 built with `-O3` and LTO, timed around `makeChunk`. All numbers
on this page are from the build that `./dev tuned` makes, unless they say otherwise. It is built with what was counted in a
trial run, and Luanti is not. `./dev build` is 3 to 14% slower.

| Region | Luanti | bluanti | Faster |
|---|---|---|---|
| minetest_game, surface | 70.3 ms | 6.3 ms | 11.2× |
| minetest_game, far from the centre | 55.5 ms | 4.0 ms | 13.7× |
| minetest_game, 1000 nodes down | 55.2 ms | 5.7 ms | 9.6× |
| devtest | 49.4 ms | 3.0 ms | 16.4× |
| flat, with hills and lakes | 37.1 ms | 2.8 ms | 13.0× |
| v5 | 45.0 ms | 2.9 ms | 15.5× |
| carpathian, with rivers | 53.4 ms | 4.1 ms | 12.9× |
| valleys | 51.4 ms | 3.5 ms | 14.6× |
| fractal | 48.5 ms | 4.8 ms | 10.1× |
| v7 with floatlands | 58.6 ms | 4.8 ms | 12.2× |
| v6, meadows and taiga | 25.2 ms | 3.6 ms | 7.1× |
| v6, jungle and desert | 25.2 ms | 3.3 ms | 7.6× |
| v6, tundra and taiga | 25.1 ms | 3.8 ms | 6.7× |
| v6, flat, without flowing mud | 15.8 ms | 3.0 ms | 5.3× |
| v6 with devtest | 31.4 ms | 3.0 ms | 10.5× |

v6 gains less than most: Luanti itself needs only about half as long for it as for the others.

These numbers cover the C++ part of map generation only: no Lua, no saving, no network. Repeat them with `./dev speed`.

Complete servers with minetest_game, while a mod has 400 chunks next to each other generated, including Lua callbacks and
saving, with liquids flowing on both sides. The first row has the default settings: Luanti then uses one thread for this generator, because with more its
worlds can have [unfinished slices](https://github.com/luanti-org/luanti/issues/9357). In bluanti the threads never work on
chunks that touch, and the result is checked to be exactly what one thread makes, so it uses 8 by default.

| | Luanti, per chunk | bluanti, per chunk | Faster | Luanti, until all is saved | bluanti | Faster |
|---|---|---|---|---|---|---|
| Default settings | 88.6 ms | 3.5 ms | 25× | 36.5 s | 2.8 s | 13× |
| 4 threads each | 30.0 ms | 4.5 ms | 6.7× | 13.0 s | 3.0 s | 4.3× |
| 14 threads each | 20.9 ms | 2.8 ms | 7.5× | 10.0 s | 2.4 s | 4.1× |

The times until all is saved include starting and stopping the server. bluanti generates faster than it saves, so in a
large area saving sets the pace: 1600 chunks with 14 threads each took 5.0 ms per chunk in bluanti and 19.6 ms in Luanti,
measured with an earlier build. The longest that players would have had to wait was 0.13 s in bluanti and 0.4 to 1.5 s in
Luanti. A thread writes the
world to disk while the server goes on, and blocks that nobody needs leave memory as in Luanti, or earlier when there are
more than 65,000. From 131,000 on, which take two gigabytes, generating waits for saving.

With many threads bluanti is limited by the speed of the memory and of SQLite, and still not ten times as fast as Luanti. Repeat this with
`./dev explore`. Luanti runs in Docker on the same computer.

Loading those 400 chunks from disk again takes Luanti 85.5 us per block and bluanti 9.0 us (9.5×). Several threads read
and unpack blocks that are wanted soon. When a mod then changes a node in each of the 50,000 blocks, Luanti stands still
for 1.9 s while it saves them, and bluanti goes on. Repeat this with `./dev reload`.

Players who walk away from each other through a finished world and look around, in processor cores used:

| Players | Luanti | bluanti | Less |
|---|---|---|---|
| 10 | 0.36 | 0.08 | 4.5× |
| 40 | 0.82 | 0.18 | 4.6× |
| 80 | 1.49 | 0.31 | 4.9× |

With 80 players the longest step took 0.11 s in bluanti and 0.53 s in Luanti, and the slowest join 0.18 s and 2.4 s.
bluanti sent up to 8% fewer new blocks (with 80 players 1769 a second against 1915), which is a small part of the
difference. bluanti needs more memory here, 328 MB against 119 MB. Repeat this with `./dev load`.

This is not ten times less, and cannot easily be: with 80 players the system alone needs about 0.1 cores to send
bluanti's messages, two thirds of what ten times less would leave for everything.

Both servers want a step every 90 ms. With an earlier build, Luanti needs 99 ms with 80 players, 104 ms with 120 and 116 ms with 160, where the
longest step takes 1.1 s. bluanti needs 90 ms with 160 players, 92 ms with 480 and 98 ms with 640, where the longest takes
0.3 s. So it holds about six to eight times as many. By then it sends more than 120 MB a second, because everybody hears
where everybody is, and most networks end before that.

## Not supported yet

- Rollback recording. Functions about it answer as in a server that has it turned off.
- Schematic decorations and the trees of v6 roll their odds from a generator seeded per chunk. Luanti uses one seeded with
  the time, so its trees differ from run to run; the comparison uses a Luanti build patched to seed it per chunk as well.

## Running a server

On Linux with systemd, as a normal user. The tools need Python 3.11.

```sh
./dev build && ./dev install    # or ./dev tuned, see below
bluantictl=~/.local/lib/bluanti/current/bluantictl
$bluantictl create home --game /path/to/minetest_game --port 30000
systemctl --user enable --now bluanti@home bluanti-backup@home.timer
journalctl --user -u bluanti@home -f
```

- **Settings** are in `~/.config/bluanti/home/server.conf`, in the format of `minetest.conf`. A new server accepts only
  players on the same computer, and none without a password. `loginctl enable-linger` keeps it running when you log out.
- **It comes back** after a crash, and when it says nothing to systemd for a minute, for example because a mod is stuck in a loop.
- **Backups** are made four times a day while the server runs, in `~/.local/share/bluanti/backups/home`. The newest 8 stay,
  and one for each of 14 days before. Each is a complete world, checked after copying. They are on the same disk, so copy
  them somewhere else too. `$bluantictl restore home` puts the newest one in place and keeps the world that was there.
- **While a program copies the map**, SQLite keeps it locked. Luanti stops with an error after three seconds of that. Here
  changes stay in memory until the file is free. A server that is told to stop waits up to a minute for it.
- **Updating**: `./dev build && ./dev install`, then `systemctl --user restart bluanti@home`. `$bluantictl rollback` goes
  back to the build before.
- **What a break-in could reach**: the server can read the system's programs, its game and its settings, and write only to
  its world (Landlock, through `setpriv` of util-linux 2.41 or later; without it the log has a warning). System calls and
  kinds of sockets are limited too. It can still open network connections.

`./dev service` checks all of this but the timer.

## Building

You need the [Blood toolchain](https://github.com/anomalyco/blood) 0.0.28. The comparisons also need Docker and
Python 3.14.

```sh
./dev setup        # once: fetches LuaJIT and Blood's SQLite package at fixed commits and builds them (needs git, make, a C compiler)
./dev build        # bin/bluanti
./dev tuned        # the same, 3 to 14% faster: lets a server work for a minute first and builds for what it did (needs
                   # llvm-profdata, Python and what ./dev reference fetches)
./dev test         # unit tests
./dev reference    # once: builds the real Luanti in Docker and generates the comparison worlds
./dev parity       # compares every node
./dev api          # compares the results of Lua calls
./dev nature       # compares liquids, block modifiers and falling nodes, step by step
./dev defs         # compares the definitions of two loaded games
./dev resave       # rewrites the real server's worlds and checks that nothing changes
./dev threads      # checks that several threads make the same world as one
./dev speed        # times the generators of both; ./dev speed flat v5 does so for the worlds named
./dev explore      # times both complete servers while they generate a large area
./dev reload       # times both while they load that area from disk and save all of it
./dev load         # measures both servers with 10, 40 and 80 players
./dev wire         # joins both servers with a test client and compares every message
./dev play         # the same while the client digs, places, crafts, cooks and fills in forms
./dev meet         # the same with two players and a mod that sends everything a server can send
./dev burst        # the same while many things change in one step, message by message
./dev client       # the official client joins on a hidden screen and takes pictures
./dev service      # installs a service in a folder of its own; crashes, hangs, backs up and restores it
./dev install      # puts this build in place as services of the current user
./dev gate         # everything that must pass before a commit
```

## Licence

LGPL-2.1-or-later, like Luanti: much of this code is a port of Luanti's. See [LICENSE](LICENSE). Luanti is
copyright its [contributors](https://github.com/luanti-org/luanti/graphs/contributors). `share/builtin` is Luanti's own
Lua code, unchanged. `tools/bsqlite.patch` changes one rule of Blood's SQLite package, so that it opens the databases of Luanti's
accounts. `native/lstrpack.c` is by Roberto Ierusalimschy (MIT, see `native/lstrpack.LICENSE`).
