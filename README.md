# bluanti

[Luanti](https://www.luanti.org) (formerly Minetest) rebuilt in [Blood](https://github.com/anomalyco/blood), for speed.
The goal is a server that official Luanti 5.18 clients can join and that runs existing games, at ten times the speed.

**Status: early.** The world generator is done, and games load. There is no playable server yet. See [PROGRESS.md](PROGRESS.md).

## What works

- **Map generator v7**, identical to Luanti 5.18.1 node for node, including light and rotation: terrain, mountains,
  rivers, biomes, tunnels, caverns, caves, all six ore types, dungeons, decorations, schematics, dust, lighting.
- It is checked on 33 map chunks (about 29 million nodes) in four regions, with the registered content of
  minetest_game and devtest. The only differences are chests that minetest_game's Lua code adds afterwards.
- **World files**: reads and writes `map.sqlite` with block format 29. All 7,207 blocks of the four reference worlds
  hold the same bytes after bluanti rewrites them, read back with the standard SQLite and zstd libraries. Older block
  formats are refused, and the program does not use this for playing yet.
- **Lua mods load.** Blood hosts LuaJIT, runs Luanti's own `builtin` and every mod of minetest_game and devtest. Their
  nodes, biomes, ores, decorations and aliases (43,589 values) come out the same as in Luanti. So do the results of
  19,635 calls to item stacks, inventories, crafting, settings, schematics, JSON and other helpers, most of them random.
- **Mod security** is always on: mods reach files in their world and nothing else, no bytecode, no `ffi`. Mods that ask
  for an insecure environment or HTTP do not get it.
- Functions that touch the running world (nodes, players, entities) are not there yet. Calling one is an error that says so.

## Speed

Time per map chunk (80×80×80 nodes) in the generator itself, one thread each, same chunks, on a Ryzen 7 2700.
Both sides show the best of several runs. Luanti is 5.18.1 built with `-O3` and LTO, timed around `makeChunk`.

| Region | Luanti | bluanti | Faster |
|---|---|---|---|
| minetest_game, surface | 68.9 ms | 7.4 ms | 9.3× |
| minetest_game, far from the centre | 55.0 ms | 5.0 ms | 11.0× |
| minetest_game, 1000 nodes down | 54.1 ms | 5.9 ms | 9.2× |
| devtest | 46.8 ms | 3.3 ms | 14.0× |

These numbers cover the C++ part of map generation only: no Lua, no saving, no network. Repeat them with `./dev speed`.

## Not supported yet

- Network, players, and everything that happens in a running world.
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
./dev speed        # times both
./dev gate         # everything that must pass before a commit
```

## Licence

LGPL-2.1-or-later, like Luanti: much of this code is a port of Luanti's. See [LICENSE](LICENSE). Luanti is
copyright its [contributors](https://github.com/luanti-org/luanti/graphs/contributors). `share/builtin` is Luanti's own
Lua code, unchanged. `native/lstrpack.c` is by Roberto Ierusalimschy (MIT, see `native/lstrpack.LICENSE`).
