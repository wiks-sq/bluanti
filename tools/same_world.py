"""Compares the blocks of two worlds with the real SQLite and zstd: python3 -I same_world.py THEIRS OURS"""
import sqlite3
import sys
from compression import zstd


def blocks(world):
    db = sqlite3.connect(f"file:{world}/map.sqlite?mode=ro", uri=True)
    problem = db.execute("PRAGMA integrity_check").fetchone()[0]
    if problem != "ok":
        sys.exit(f"{world}: {problem}")
    return {(x, y, z): data for x, y, z, data in db.execute("SELECT x, y, z, data FROM blocks")}


theirs, ours = blocks(sys.argv[1]), blocks(sys.argv[2])
if not theirs or theirs.keys() != ours.keys():
    sys.exit(f"different blocks are stored: {len(theirs)} and {len(ours)}")
changed = [p for p, d in theirs.items() if d[0] != ours[p][0] or zstd.decompress(d[1:]) != zstd.decompress(ours[p][1:])]
rewritten = sum(theirs[p] != ours[p] for p in theirs)
size = sum(map(len, ours.values())) / sum(map(len, theirs.values()))
print(f"{len(theirs)} blocks, {rewritten} compressed differently, {len(changed)} changed, size {size:.2f}x")
if changed:
    sys.exit(f"first changed block: {changed[0]}")
