#!/usr/bin/env python3
"""Many players at once: crowd.py PORT PLAYERS CPU_FILE OUT [--range BLOCKS] [--window SECONDS] [--rate JOINS]

They join ten each second, or JOINS, fly away from each other at walking speed and look around, like people exploring. When all of
them have been there for ten seconds, the window begins that counts. CPU_FILE says how much time the server has used: the
cpu.stat of a control group, or the stat of a process. OUT gets one JSON object.
"""
import argparse, json, math, multiprocessing, os, random, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "wire"))
from client import Player

EACH = 8  # players in one process
SPEED = 4.0


class Visitor(Player):
    """A player that remembers which blocks it got, so that those sent again can be told apart."""
    def __init__(self, *rest):
        super().__init__(*rest)
        self.places, self.again = set(), 0

    def handle(self, lane, m):
        if m[:2] == b"\x00\x20":
            if m[2:8] in self.places: self.again += 1
            self.places.add(m[2:8])
        super().handle(lane, m)


def cpu_seconds(path):
    with open(path) as f: said = f.read()
    if said.startswith("usage_usec"): return int(said.split()[1]) / 1e6
    fields = said.rsplit(")", 1)[1].split()
    return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")


def play(a, first, begin, start, out):
    """The players of one process, each with its own direction."""
    crowd, log = [], []
    todo = list(range(first, min(first + EACH, a.players)))
    end = start + a.window
    marks = [start, end]
    while time.monotonic() < end + 0.5:
        now = time.monotonic()
        while todo and now >= begin + todo[0] / a.rate:
            i = todo.pop(0)
            p = Visitor("127.0.0.1", a.port, f"visitor{i}")
            p.range, p.number, p.at_mark, p.first = a.range, i, [], None
            crowd.append(p)
        for p in crowd:
            p.step(0)
            if p.joined is None: continue
            if p.first is None: p.first, p.home = now, list(p.pos)
            t = now - p.first
            way = 2 * math.pi * p.number / a.players
            far = SPEED * t
            p.pos = [p.home[0] + math.sin(-way) * far, 32.0, p.home[2] + math.cos(way) * far]
            p.pitch, p.yaw = 15.0, (math.degrees(way) + 40 * math.sin(t / 3)) % 360
            if len(p.at_mark) == 0 and t >= 5: p.at_mark.append(p.blocks)
        if marks and now >= marks[0]:
            marks.pop(0)
            log.append([(p.blocks, p.net.bytes, p.again) for p in crowd])
            if first == 0: crowd[0].do(["chat", "tally" if marks else "tallied"])
        time.sleep(0.002)
    for p in crowd: p.leave()
    out.put({"joined": [p.joined for p in crowd], "blocks_after_5s": [p.at_mark[0] if p.at_mark else 0 for p in crowd],
             "lost": sum(p.net.closed or p.denied is not None for p in crowd),
             "window": [[y - x for x, y in zip(a_, b)] for a_, b in zip(*log)] if len(log) == 2 else []})


def main():
    p = argparse.ArgumentParser()
    p.add_argument("port", type=int)
    p.add_argument("players", type=int)
    p.add_argument("cpu")
    p.add_argument("out")
    p.add_argument("--range", type=int, default=10)
    p.add_argument("--window", type=float, default=15)
    p.add_argument("--rate", type=float, default=10)
    a = p.parse_args()
    begin = time.monotonic() + 0.5
    start = begin + a.players / a.rate + 10
    results = multiprocessing.Queue()
    crews = [multiprocessing.Process(target=play, args=(a, first, begin, start, results)) for first in range(0, a.players, EACH)]
    idle = cpu_seconds(a.cpu)
    for c in crews: c.start()
    time.sleep(max(start - time.monotonic(), 0))
    before, t0 = cpu_seconds(a.cpu), time.monotonic()
    time.sleep(a.window)
    after, t1 = cpu_seconds(a.cpu), time.monotonic()
    parts = [results.get(timeout=30) for _ in crews]
    for c in crews: c.join(10)
    flat = lambda key: [v for part in parts for v in part[key]]
    joined = flat("joined")
    if None in joined or sum(part["lost"] for part in parts):
        sys.exit(f"{joined.count(None)} of {a.players} players never joined, {sum(part['lost'] for part in parts)} were thrown out")
    window = flat("window")
    with open(a.out, "w") as f:
        json.dump({"players": a.players, "cpu_joining": before - idle, "cpu_window": (after - before) / (t1 - t0), "join_worst": max(joined),
                   "join_mean": sum(joined) / len(joined), "blocks_after_5s": sum(flat("blocks_after_5s")) / a.players,
                   "blocks_per_second": sum(w[0] for w in window) / a.window, "mb_per_second": sum(w[1] for w in window) / a.window / 1e6,
                   "again_per_second": sum(w[2] for w in window) / a.window}, f)


if __name__ == "__main__": main()
