# bluanti

[Luanti](https://www.luanti.org) (formerly Minetest) rebuilt in [Blood](https://github.com/anomalyco/blood), for speed.
The goal is a server that official Luanti 5.18 clients can join and that runs existing games, at ten times the speed.

**Status: early.** The world generator is done, games load, and their Lua code runs. The network code is new: a test client
logs in and receives the world, but no official client has been tried yet. See [PROGRESS.md](PROGRESS.md).

## What works

- **Map generator v7**, identical to Luanti 5.18.1 node for node, including light and rotation: terrain, mountains,
  rivers, biomes, tunnels, caverns, caves, all six ore types, dungeons, decorations, schematics, dust, lighting.
- It is checked on 33 map chunks (about 29 million nodes) in four regions, with the registered content of
  minetest_game and devtest. The only differences are chests that minetest_game's Lua code adds afterwards.
- **World files**: reads and writes `map.sqlite` with block format 29. All 7,207 blocks of the four reference worlds
  hold the same bytes after bluanti rewrites them, read back with the standard SQLite and zstd libraries. Older block
  formats are refused.
- **Lua mods load.** Blood hosts LuaJIT, runs Luanti's own `builtin` and every mod of minetest_game and devtest. Their
  nodes, biomes, ores, decorations and aliases (43,589 values) come out the same as in Luanti. So do the results of
  40,699 calls, most of them random: items, inventories, crafting, nodes and light, metadata, timers, entities and
  collisions, raycasts, path finding, VoxelManip, schematics, async jobs, scripts of the map generator and more.
- **Mod security** is always on: mods reach files in their world and nothing else, no bytecode, no `ffi`. Mods that ask
  for an insecure environment or HTTP do not get it.
- **Network**: Luanti's reliable UDP protocol, SRP logins, definitions, media and blocks. The server listens on 127.0.0.1
  unless `bind_address` says otherwise, and accepts protocol 54 only, which is that of 5.18.

## Speed

Time per map chunk (80×80×80 nodes) in the generator itself, one thread each, same chunks, on a Ryzen 7 2700.
Both sides show the best of several runs. Luanti is 5.18.1 built with `-O3` and LTO, timed around `makeChunk`.

| Region | Luanti | bluanti | Faster |
|---|---|---|---|
| minetest_game, surface | 68.7 ms | 7.6 ms | 9.0× |
| minetest_game, far from the centre | 55.0 ms | 4.6 ms | 11.9× |
| minetest_game, 1000 nodes down | 54.2 ms | 6.0 ms | 9.0× |
| devtest | 47.0 ms | 3.5 ms | 13.5× |

These numbers cover the C++ part of map generation only: no Lua, no saving, no network. Repeat them with `./dev speed`.

Complete servers with minetest_game, while a mod has 196 chunks next to each other generated, including Lua callbacks and
saving. The first row has the default settings: Luanti then uses one thread for this generator, because with more its
worlds can have [unfinished slices](https://github.com/luanti-org/luanti/issues/9357). In bluanti the threads never work on
chunks that touch, and the result is checked to be exactly what one thread makes, so it uses 8 by default.

| Time per chunk | Luanti | bluanti | Faster |
|---|---|---|---|
| Default settings | 86 ms | 3.9 ms | 22× |
| 4 threads each | 22.8 ms | 4.8 ms | 4.7× |
| 14 threads each | 16.3 ms | 4.1 ms | 4.0× |

With many threads bluanti is limited by the speed of the memory, and still far from ten times Luanti. Repeat this with
`./dev explore`. Luanti runs in Docker on the same computer.

## Not supported yet

- Active block modifiers and flowing liquids.
- Rollback recording. Functions about it answer as in a server that has it turned off.
- Digging, placing, inventories, forms, sounds and particles are written but not yet compared with Luanti.
- Floatlands and the other map generators (v5, v6, carpathian, valleys, flat, fractal, singlenode).
- Schematic decorations roll their odds from a generator seeded per chunk. Luanti uses one seeded with the time, so
  its trees differ from run to run; the comparison uses a Luanti build patched to seed it per chunk as well.

## Building

You need the [Blood toolchain](https://github.com/anomalyco/blood) 0.0.28. The comparisons also need Docker and
Python 3.14.

```sh
./dev setup        # once: fetches LuaJIT at a fixed commit and builds it (needs git, make and a C compiler)
./dev build        # bin/bluanti
./dev test         # unit tests
./dev reference    # once: builds the real Luanti in Docker and generates the comparison worlds
./dev parity       # compares every node
./dev api          # compares the results of Lua calls
./dev defs         # compares the definitions of two loaded games
./dev resave       # rewrites the real server's worlds and checks that nothing changes
./dev threads      # checks that several threads make the same world as one
./dev speed        # times the generators of both
./dev explore      # times both complete servers while they generate a large area
./dev wire         # joins both servers with a test client and compares every message (still finds differences)
./dev gate         # everything that must pass before a commit
```

## Licence

LGPL-2.1-or-later, like Luanti: much of this code is a port of Luanti's. See [LICENSE](LICENSE). Luanti is
copyright its [contributors](https://github.com/luanti-org/luanti/graphs/contributors). `share/builtin` is Luanti's own
Lua code, unchanged. `native/lstrpack.c` is by Roberto Ierusalimschy (MIT, see `native/lstrpack.LICENSE`).
