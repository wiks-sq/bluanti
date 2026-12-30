#!/usr/bin/env python3
"""Compares the definitions that bluanti and the real Luanti dumped (defs.json) after loading the same game.

usage: same_defs.py BLUANTI_DEFS LUANTI_DEFS...

Give several runs of Luanti: what differs between those has no fixed value (ids of nodes that a mod registers while
walking an unordered table), so there bluanti may differ too. That is counted and shown. Pictures inside texture names
are compared by their pixels, because each zlib version packs them differently.
Prints the other differences with their paths. Exits 1 when there is any.
"""
import base64
import json
import re
import sys
import zlib

PNG = re.compile(r"\[png:([A-Za-z0-9+/]+)=*")


def pixels(match):
    """The header and the unpacked rows of a PNG."""
    data = base64.b64decode(match[1] + "=" * (-len(match[1]) % 4))
    at, header, packed = 8, b"", b""
    while at < len(data):
        size, kind = int.from_bytes(data[at : at + 4], "big"), data[at + 4 : at + 8]
        body = data[at + 8 : at + 8 + size]
        if zlib.crc32(kind + body) != int.from_bytes(data[at + 8 + size : at + 12 + size], "big"):
            raise ValueError("a picture has a wrong checksum")
        header, packed = (body if kind == b"IHDR" else header), (packed + body if kind == b"IDAT" else packed)
        at += size + 12
    return f"[pixels {header.hex()} {zlib.decompress(packed).hex()}"


def flat(value, path=""):
    """Every single value with its path."""
    if isinstance(value, dict):
        items = value.items()
    elif isinstance(value, list):
        items = ((i + 1, v) for i, v in enumerate(value))
    else:
        if isinstance(value, str):
            value = PNG.sub(pixels, value)
        elif isinstance(value, int) and not isinstance(value, bool):
            value = float(value)
        return {path: value}
    out = {}
    for key, inner in items:
        out.update(flat(inner, f"{path}.{key}"))
    return out or {path: "empty"}


def short(value):
    return repr(value)[:100]


def main():
    ours, *theirs = (json.load(open(path, encoding="utf-8")) for path in sys.argv[1:])
    counts = ", ".join(f"{len(theirs[0][kind] or ())} {kind}" for kind in ("nodes", "biomes", "ores", "decorations", "aliases"))
    ours, theirs = flat(ours), [flat(one) for one in theirs]
    wrong, loose = [], 0
    for path in sorted(ours.keys() | theirs[0].keys()):
        mine, wanted = ours.get(path, "nothing"), {repr(one.get(path, "nothing")) for one in theirs}
        if repr(mine) in wanted:
            continue
        if len(wanted) > 1:
            loose += 1
        else:
            wrong.append(f"{path}: {short(theirs[0].get(path, 'nothing'))} in Luanti, {short(mine)} in bluanti")
    for line in wrong[:40]:
        print(line)
    print(f"{counts}; {len(theirs[0])} values: {len(wrong)} wrong, {loose} that change between runs of Luanti too")
    return 1 if wrong or len(theirs[0]) < 1000 else 0


sys.exit(main())
