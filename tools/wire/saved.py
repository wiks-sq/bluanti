#!/usr/bin/env python3
"""Compares what two servers wrote down about players after the same recording. usage: saved.py WORLD_A WORLD_B

Everything has to be equal, but for the times at which it was written."""
import sqlite3, sys

TABLES = {
    "player": "name, pitch, yaw, posX, posY, posZ, hp, breath",
    "player_metadata": "player, metadata, value",
    "player_inventories": "player, inv_id, inv_width, inv_name, inv_size",
    "player_inventory_items": "player, inv_id, slot_id, item",
}


def rows(world, table, columns):
    db = sqlite3.connect(f"file:{world}/players.sqlite?mode=ro", uri=True)
    try:
        return set(db.execute(f"select {columns} from {table}")), db.execute(f"select count(*) from {table}").fetchone()[0]
    finally:
        db.close()


if len(sys.argv) != 3: sys.exit(__doc__)
different = 0
for table, columns in TABLES.items():
    (a, many_a), (b, many_b) = (rows(world, table, columns) for world in sys.argv[1:])
    print(f"{table}: {many_a} rows, here {many_b}")
    different += many_a != many_b
    for who, only in (("only the reference has", a - b), ("only this server has", b - a)):
        for row in sorted(only, key=repr)[:5]: print(f"  {who} {row}")
        different += len(only)
print(f"saved: {different} differences" if different else "saved: ok")
sys.exit(1 if different else 0)
