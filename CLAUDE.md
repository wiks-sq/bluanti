# Working on bluanti

Luanti 5.18.1 rebuilt in Blood. Read `PROGRESS.md` for what is next.

- Run `./dev gate` before every commit. It must end in `gate: ok`.
- Behaviour comes from the original source, quirks included. Port it, then prove it with `./dev parity`. Never adjust
  the comparison to make it pass.
- Speed claims come from `./dev speed` on a quiet machine, both sides measured in the same run.
- Reference source, games and generated worlds live in `~/.cache/luanti-ref` (`./dev reference` makes them).

## Map

| File | Holds |
|---|---|
| `random.blood`, `noise.blood` | Luanti's random generators and noise, bit for bit |
| `nodes.blood`, `value.blood`, `register.blood` | Node table, loose game data, and turning one into the other |
| `volume.blood`, `map.blood` | The box of nodes being generated, and the blocks in memory |
| `live.blood`, `world_calls.blood` | The running world: loading, generating, changing and saving blocks; the functions Lua calls on it |
| `keeper.blood` | The thread that saves blocks, and letting go of blocks nobody needs |
| `ahead.blood` | The threads that read blocks which are wanted soon, and ask the file which ones it has |
| `ledger.blood` | Which blocks the file of the map has, for when it is away or was never asked |
| `lend.blood`, `native/lend.c` | How other threads read blocks while the server's thread may change them, and what to check afterwards |
| `crew.blood` | Threads that generate chunks, and which chunk is next |
| `jobs.blood` | Lua states on other threads: async jobs, scripts of the generator, values they share |
| `relight.blood` | Light after changes, ported from `voxelalgorithms.cpp` |
| `bodies.blood`, `shapes.blood`, `collide.blood` | Where objects are and how they move, boxes of nodes, collisions from `collision.cpp` |
| `active.blood`, `object_calls.blood` | Awake blocks, node timers, objects saved in blocks; what Lua calls for all of these |
| `flow.blood`, `modifiers.blood`, `nature_calls.blood` | Liquids; active and loading block modifiers; what Lua calls for them |
| `ray.blood`, `path.blood`, `seek_calls.blood` | Raycasts, ways to walk, and what Lua calls for them and for node boxes |
| `tree.blood`, `build_calls.blood` | L-system trees; schematics, trees, ores, decorations and climate for Lua |
| `block.blood`, `wire.blood`, `storage.blood` | One block and its disk and network formats, big-endian reading and writing, `map.sqlite` |
| `mapgen.blood` | Stages of all generators in order, and v7's: terrain, heights, biomes, dust |
| `lands.blood`, `valleys.blood`, `fractal.blood` | The ground of the other generators: flat, v5 and carpathian; valleys; fractal |
| `v6.blood`, `mud.blood`, `v6_caves.blood`, `v6_trees.blood` | v6, which has stages of its own: ground, biomes and grass; mud and how it flows; caves; trees |
| `libm.blood` | `expf` and `powf` with the very bits of the C library that Luanti uses |
| `biome.blood`, `caves.blood`, `ores.blood`, `dungeon.blood`, `decorations.blood`, `light.blood` | The other stages |
| `map_settings.blood`, `share/map_defaults.conf` | `map_meta.txt` and what the generator reads from it |
| `noise_calls.blood` | Noise for mods |
| `lane.blood`, `post.blood`, `net_calls.blood` | One client's reliable and split messages; the thread that owns the socket; what Lua calls to send |
| `mailbag.blood`, `native/post.c` | Many datagrams in one system call. Both declare the same structs |
| `srp.blood`, `sql.blood` | Logins without sending passwords; SQLite for Lua (players, accounts, mod storage) |
| `viewers.blood`, `viewer_calls.blood` | Which block each client gets next, and node changes for those who have them |
| `walk.blood`, `sight.blood`, `recall.blood` | The order in which places around a client are looked at; what hides a block from a camera; what is remembered about those places |
| `settings.blood`, `mods.blood` | Configuration files; finding a game's mods and their loading order |
| `host.blood`, `native/` | Blood functions that Lua calls, and the C glue to LuaJIT. `native/bridge.def` lists every one |
| `share/engine/` | The Lua side of the engine: sandbox, item stacks, inventories, crafting, definitions |
| `share/engine/clients.lua`, `wire.lua`, `wire_defs.lua`, `media.lua` | Joining and leaving; writing messages, definitions and files for clients |
| `share/engine/players.lua`, `player_calls.lua`, `objects_wire.lua`, `viewers.lua` | Players, their methods, objects and blocks they see |
| `share/engine/interact.lua`, `inventory_actions.lua`, `effects.lua`, `client_info.lua` | What clients do: dig, place, move items, forms; sounds, particles, mod channels |
| `share/engine/nature.lua` | The Lua side of liquids and block modifiers |
| `share/engine/database.lua` | Players, accounts and mod storage on disk |
| `share/builtin/` | Luanti's own Lua code, unchanged. Never edit it |
| `parity.blood`, `speed.blood`, `main.blood` | Comparison, timing, command line |
| `tools/wire/` | A client that records what a server sends, and the comparison of two recordings (`./dev wire`); `play.txt` is what it does for `./dev play`, `meet.txt` and the mod `stage` are for `./dev meet`, `burst.txt` and the mod `burst` for `./dev burst` |
| `tools/load/` | A crowd of test clients that walks around on both servers, and what that costs (`./dev load`) |
| `tools/client/` | What the official client does on a hidden screen (`./dev client`) |
| `tools/reference/` | The real Luanti in Docker, the mod that dumps its definitions, and the games `probe` and `nature` that run in both servers |
| `tools/deploy/` | Services, backups and updates: `bluantictl`, the units, `start` (which files a server may reach), and `check.py` (`./dev service`) |
| `vendor/`, `tools/bsqlite.patch` | LuaJIT and Blood's SQLite package, both made by `./dev setup`; the change to the latter |

## Lua notes

- Files in `share/engine` are trusted and see `ffi`. Nothing they hand to mods may lead back to it: objects are tables
  with a class from `E.class`, or plain structs without pointers. Check arguments, because mods pass anything.
- Objects: `object.lua` keeps the state of an object in a private table by reference. Its place and speed are in the struct
  `Body`, which is declared twice, in `bodies.blood` and `object.lua`. Call `bl_body_moved` after changing a position.
- `environment.lua` has the order of a step. The probe replays Luanti's step lengths (`replay_steps`), so movement can be
  compared exactly.
- Calls from Lua get at the world with `with_live`, or `box_take<Held>` and `box_put<Held>` around `held.w[0]`.
- A new API function: read its C++ source, write it, add calls to `tools/reference/probe`, run `./dev api`. The probe
  runs in the real Luanti too, so it says what the right result is.
- Every Lua state runs the same files. `E.env` says which kind it is; `states.lua` has what differs. Definitions travel
  as "parts" (`E.add_part`), other values through `pack.lua`. New engine objects that may travel need `E.packable`.
- `missing.lua` turns functions that do not exist yet into errors that name them.

- Once `classify` has noted what a box holds (`Volume.marked`), stages that change nodes use `Volume.place`, or call `remark`
  afterwards. The light stage no longer looks at the nodes themselves.
- `world.lua` reads nodes straight from the engine's memory through `bridge.view`, so the hash in `find_slot` must stay the
  one in `map.blood`. Every Blood function that can load blocks ends with `w.show()`.
- Whatever changes nodes or light of a block must raise its `edition` or set `dirty`: threads that generate or save read
  blocks where they are and rely on it. Remove blocks with `w.let_go`, never with `map.take`.

## Blood notes

- Locals are mutable without `mut`. Text is built with `"${x}"`. A map is walked with `.keys()`.
- `@overflow(wrap)` on hot functions removes overflow checks. Build with `--lto thin`, or hot loops run at half speed.
- Hot passes work on 16 columns at a time: node ids in `u16x16`, state in `u32` bit masks, and a scalar loop over the
  few set bits that need real work.
