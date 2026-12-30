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
| `block.blood`, `wire.blood`, `storage.blood` | One block and its disk and network formats, big-endian reading and writing, `map.sqlite` |
| `mapgen.blood` | v7 stages in order: terrain, heights, biomes, dust |
| `biome.blood`, `caves.blood`, `ores.blood`, `dungeon.blood`, `decorations.blood`, `light.blood` | The other stages |
| `parity.blood`, `speed.blood`, `main.blood` | Comparison, timing, command line |
| `tools/reference/` | The real Luanti in Docker, and the mod that dumps its definitions |

## Blood notes

- Locals are mutable without `mut`. Text is built with `"${x}"`. A map is walked with `.keys()`.
- `@overflow(wrap)` on hot functions removes overflow checks. Build with `--lto thin`, or hot loops run at half speed.
- Hot passes work on 16 columns at a time: node ids in `u16x16`, state in `u32` bit masks, and a scalar loop over the
  few set bits that need real work.
