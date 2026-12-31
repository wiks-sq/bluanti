#!/usr/bin/env python3
"""Compares two outputs of the probe mod, line by line. usage: same_calls.py LUANTI BLUANTI LEAST_LINES [EXAMPLES]

Differences are grouped by call, with a few examples each. Exits 1 when there is any, or when too few calls ran.
"""
import collections
import re
import sys


def main():
    luanti, bluanti = (open(path, encoding="utf-8", errors="backslashreplace").read().splitlines() for path in sys.argv[1:3])
    least = int(sys.argv[3])
    examples = int(sys.argv[4]) if len(sys.argv) > 4 else 2
    groups = collections.defaultdict(list)
    for number, (a, b) in enumerate(zip(luanti, bluanti), 1):
        if a != b:
            call = a.split(" -> ")[0]
            result = re.match(r'"(\w+)', a.split(" -> ")[1]) if call in ("change",) or call.startswith(("inv ", "meta ")) else None
            groups[" ".join(re.findall(r"^\s*[a-z_A-Z]+", call)).strip() + (" " + result[1] if result else "")].append((number, a, b))
    for name, lines in sorted(groups.items(), key=lambda item: item[1][0][0]):
        print(f"{name}: {len(lines)} differ")
        for number, a, b in lines[:examples]:
            print(f"  {number} Luanti  {a[:260]}\n  {number} bluanti {b[:260]}")
    different = sum(map(len, groups.values())) + abs(len(luanti) - len(bluanti))
    print(f"{len(luanti)} calls, {different} with another result")
    return 1 if different or len(luanti) < least else 0


sys.exit(main())
