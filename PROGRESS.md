# Progress

The order is by what a playable, compatible server needs next. "Done" means checked against Luanti 5.18.1.

- [x] Noise, random generators: bit-identical, unit tests with values from the original code
- [x] v7 map generator: identical in four test regions, 9–13.5 times faster per thread
- [ ] Generate chunks on all cores (neighbouring chunks never at the same time)
- [x] LuaJIT inside Blood, calling the engine through `ffi`, with Luanti's mod security
- [x] Luanti's `builtin` and two games load: 43,589 values of their definitions are the same as in Luanti
- [x] Item stacks, inventories, crafting, tools, settings, schematics, JSON, colours, checked by calling them in both servers
- [x] The world as mods see it: nodes, light after every change, metadata, timers, searches, VoxelManip, noise and random
  numbers
- [x] Entities, dropped items, collisions, attachments, active blocks and node timers: 260 entities on an obstacle course
  are in the same place to the last bit for 45 steps
- [x] Raycasts, node boxes, path finding, placing and saving schematics, growing trees, ores and decorations on a
  VoxelManip, climate, AreaStore, translations (.tr, .po, .mo). With the three lines above, over 40,000 calls give Luanti's
  results
- [ ] Pass devtest's unit tests: needs async jobs and map generator scripts in Lua states of their own
- [x] The map's own settings (`map_meta.txt`), also when mods change them
- [ ] Mod storage on disk, scripts for map generator threads
- [x] Block format 29, zstd, `map.sqlite`: every block of the four reference worlds is unchanged after bluanti rewrites it
- [ ] Let the real Luanti run on a world bluanti saved; time loading and saving on both sides
- [ ] Network: reliable UDP, login (SRP), definitions, media, block sending
- [ ] A real client joins, walks, digs and places
- [ ] Active block modifiers, liquids, falling nodes, chests and furnaces in use
- [ ] Load test against Luanti: players, blocks per second, step time, memory
- [ ] Deployment: service file, backups, configuration
- [ ] Further speedups until measurements show none are left
