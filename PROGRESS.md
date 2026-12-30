# Progress

The order is by what a playable, compatible server needs next. "Done" means checked against Luanti 5.18.1.

- [x] Noise, random generators: bit-identical, unit tests with values from the original code
- [x] v7 map generator: identical in four test regions, 9–14 times faster per thread
- [ ] Generate chunks on all cores (neighbouring chunks never at the same time)
- [ ] LuaJIT inside Blood, calling the engine through `ffi`
- [ ] Run Luanti's `builtin` and load a game; compare registered definitions with Luanti's
- [x] Block format 29, zstd, `map.sqlite`: every block of the four reference worlds is unchanged after bluanti rewrites it
- [ ] Let the real Luanti run on a world bluanti saved; time loading and saving on both sides
- [ ] Network: reliable UDP, login (SRP), definitions, media, block sending
- [ ] A real client joins, walks, digs and places
- [ ] Inventories, crafting, entities, active block modifiers, node timers, liquids
- [ ] Load test against Luanti: players, blocks per second, step time, memory
- [ ] Deployment: service file, backups, configuration
- [ ] Further speedups until measurements show none are left
