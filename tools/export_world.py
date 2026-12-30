"""Flattens a world made by the reference server for `bluanti parity`.

usage: python3 -I export_world.py WORLD_DIR

Writes WORLD_DIR/blocks.bin: for every block, i32 x, y, z, u32 generated, then 4096 u16 global
content ids, 4096 light bytes and 4096 param2 bytes, all little endian.
"""
import json
import sqlite3
import struct
import sys
from compression import zstd

world = sys.argv[1]
nodes = json.load(open(f"{world}/defs.json"))["nodes"]
ids = {name: node["id"] for name, node in nodes.items()} | {"unknown": 125, "air": 126, "ignore": 127}
db = sqlite3.connect(f"file:{world}/map.sqlite?mode=ro", uri=True)
with open(f"{world}/blocks.bin", "wb") as out:
    for x, y, z, data in db.execute("SELECT x, y, z, data FROM blocks ORDER BY z, y, x"):
        assert data[0] == 29, f"block format {data[0]}"
        raw = zstd.decompress(data[1:])
        flags, _light_done, _time, _version, count = struct.unpack_from(">BHIBH", raw)
        at = 10
        table = {}
        for _ in range(count):
            number, size = struct.unpack_from(">HH", raw, at)
            table[number] = ids[raw[at + 4:at + 4 + size].decode()]
            at += 4 + size
        assert raw[at:at + 2] == b"\x02\x02"
        at += 2
        local = struct.unpack_from(">4096H", raw, at)
        out.write(struct.pack("<iiiI", x, y, z, not flags & 8))
        out.write(struct.pack("<4096H", *[table[n] for n in local]))
        out.write(raw[at + 8192:at + 16384])
