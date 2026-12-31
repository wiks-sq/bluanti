#!/usr/bin/env python3
"""A Luanti client without graphics. It joins a server, does what a script says and records every message it gets.

client.py PORT NAME SECONDS OUT [--password P] [--do SCRIPT] [--media] [--host H] [--pace S]

SCRIPT is a file, or steps separated by ';'. Lines that start with # are left out. Each step runs PACE seconds after the one
before unless `wait` says otherwise. `dig` takes a second:
  chat TEXT | pos X Y Z [PITCH YAW] | keys BITS | item N | wait S | dig X Y Z X2 Y2 Z2 (also startdig, enddig) | place X Y Z X2 Y2 Z2
  punch WHAT | rightclick WHAT | use | second | action TEXT | fields FORM KEY=VALUE.. | node X Y Z KEY=VALUE.. | raw HEX
  channel join|leave NAME | channel say NAME TEXT | password OLD NEW | leave | join NAME [PASSWORD] | as NAME STEP
WHAT is the number of an object or its name, for the one with that name that came last. `join` lets another player come, who is
recorded in a file of their own (OUT.NAME.jsonl, OUT.NAME.2.jsonl when they come again), and `as` says who does a step: the
first player if there is no `as`. A password - is an empty one.
The FORM - is the player's own, the one of the inventory, and a VALUE has %20 for spaces. OUT gets one JSON object per line: {"t": seconds, "lane": n, "cmd": number, "data": hex}.
"""
import argparse, hashlib, json, os, random, select, socket, struct, sys, time
from compression import zstd

MAGIC = 0x4f457403
N = int("AC6BDB41324A9A9BF166DE5E1389582FAF72B6651987EE07FC3192943DB56050A37329CBB4A099ED8193E0757767A13DD52312AB4B03310D"
        "CD7F48A9DA04FD50E8083969EDB767B0CF6095179A163AB3661A05FBD5FAAAE82918A9962F0B93B855F97993EC975EEAA80D740ADBF4FF74"
        "7359D041D5C33EA71D281E446B14773BCA97B43A23FB801676BD207A436C6481F1D2B9078717461A5B9D32E688F87748544523B524B0D57D"
        "5EA77A2775D2ECFA032CFBDBF52FB3786160279004E57AE6AF874E7303CE53299CCC041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB6"
        "94B5C803D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F9E4AFF73", 16)


def H(*parts): return hashlib.sha256(b"".join(parts)).digest()
def raw(n, size=None): return n.to_bytes(size or (n.bit_length() + 7) // 8, "big")
def num(b): return int.from_bytes(b, "big")
def text(b): return struct.pack(">H", len(b)) + b
def long_text(b): return struct.pack(">I", len(b)) + b
def wide(s): return struct.pack(">H", len(s)) + s.encode("utf-16-be")


class Lane:
    def __init__(self):
        self.out, self.expect, self.waiting, self.early, self.splits, self.split_out = 65500, 65500, {}, {}, {}, 65500


class Client:
    """The transport: numbers, acknowledgements, repeating, and messages cut into pieces."""

    def __init__(self, host, port, loss=0.0):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4 << 20)
        self.sock.connect((host, port))
        self.sock.setblocking(False)
        self.id, self.lanes, self.inbox, self.closed, self.loss = 0, [Lane() for _ in range(3)], [], False, loss
        self.bytes = 0

    def datagram(self, lane, body):
        if self.loss and random.random() < self.loss: return
        try: self.sock.send(struct.pack(">IHB", MAGIC, self.id, lane) + body)
        except (ConnectionRefusedError, BlockingIOError): pass

    def reliable(self, lane, body):
        l = self.lanes[lane]
        packet = struct.pack(">BH", 3, l.out) + body
        l.waiting[l.out] = [time.monotonic(), packet]
        l.out = (l.out + 1) & 0xffff
        self.datagram(lane, packet)

    def send(self, lane, message, reliable=True):
        put = self.reliable if reliable else self.datagram
        if len(message) <= 495: return put(lane, b"\x01" + message)
        l = self.lanes[lane]
        pieces = [message[i:i + 490] for i in range(0, len(message), 490)]
        for i, piece in enumerate(pieces): put(lane, struct.pack(">BHHH", 2, l.split_out, len(pieces), i) + piece)
        l.split_out = (l.split_out + 1) & 0xffff

    def packet(self, lane, body):
        l, kind = self.lanes[lane], body[0]
        if kind == 0:
            if body[1] == 0: l.waiting.pop(struct.unpack_from(">H", body, 2)[0], None)
            elif body[1] == 1: self.id = struct.unpack_from(">H", body, 2)[0]
            elif body[1] == 3: self.closed = True
        elif kind == 1: self.inbox.append((lane, body[1:]))
        elif kind == 2:
            seq, count, i = struct.unpack_from(">HHH", body, 1)
            pieces = l.splits.setdefault(seq, {})
            pieces[i] = body[7:]
            if len(pieces) == count:
                del l.splits[seq]
                self.inbox.append((lane, b"".join(pieces[k] for k in range(count))))
        elif kind == 3:
            seq = struct.unpack_from(">H", body, 1)[0]
            self.datagram(lane, struct.pack(">BBH", 0, 0, seq))
            ahead = (seq - l.expect) & 0xffff
            if ahead < 0x8000: l.early[seq] = body[3:]
            while l.expect in l.early:
                self.packet(lane, l.early.pop(l.expect))
                l.expect = (l.expect + 1) & 0xffff

    def pump(self, wait):
        """Takes what has come within `wait` seconds and repeats what got no answer."""
        if select.select([self.sock], [], [], max(wait, 0))[0]:
            for _ in range(500):
                try: data = self.sock.recv(65536)
                except (BlockingIOError, ConnectionRefusedError): break
                if self.loss and random.random() < self.loss: continue
                self.bytes += len(data)
                magic, sender, lane = struct.unpack_from(">IHB", data)
                if magic == MAGIC and lane < 3: self.packet(lane, data[7:])
        now = time.monotonic()
        for i, l in enumerate(self.lanes):
            for seq, w in l.waiting.items():
                if now - w[0] > 0.5:
                    w[0] = now
                    self.datagram(i, w[1])
        got, self.inbox = self.inbox, []
        return got


class Player:
    """What a client says after the transport works."""

    def __init__(self, host, port, name, password="", media=False, record=None, loss=0.0):
        self.net = Client(host, port, loss)
        self.name, self.password, self.media, self.record = name.encode(), password.encode(), media, record
        self.start, self.joined, self.denied, self.blocks, self.files = time.monotonic(), None, None, 0, {}
        self.pos, self.pitch, self.yaw, self.keys, self.range = None, 0.0, 0.0, 0, 5
        self.next_pos, self.next_hello, self.item, self.got_media, self.wanted = 0, 0, 0, 0, 0
        self.objects, self.pushed, self.new_password = {}, {}, None
        self.greet()

    def say(self, cmd, body=b"", lane=1, reliable=True): self.net.send(lane, struct.pack(">H", cmd) + body, reliable)

    def greet(self):
        self.next_hello = time.monotonic() + 1
        self.say(0x02, struct.pack(">BHHH", 29, 0, 37, 54) + text(self.name), 1, False)

    def secret(self, salt): return num(H(salt, H(self.name.lower() + b":" + self.password)))

    def set_password(self):
        salt = os.urandom(16)
        self.say(0x50, text(salt) + text(raw(pow(2, self.secret(salt), N))) + bytes([not self.password]))

    def prove_password(self):
        self.a = num(os.urandom(32))
        self.A = pow(2, self.a, N)
        self.say(0x51, text(raw(self.A)) + b"\x01")

    def ready(self): self.say(0x43, bytes([5, 18, 1, 0]) + text(b"bluanti test client") + struct.pack(">H", 10))

    def handle(self, lane, m):
        cmd, body = struct.unpack_from(">H", m)[0], m[2:]
        if self.record:
            self.record.write(json.dumps({"t": round(time.monotonic() - self.start, 3), "lane": lane, "cmd": cmd, "data": body.hex()}) + "\n")
        if cmd == 0x02:
            self.next_hello = float("inf")
            mechs = struct.unpack_from(">I", body, 5)[0]
            if mechs & 4: self.set_password()
            else: self.prove_password()
        elif cmd == 0x04 and self.new_password is not None:
            self.password, self.new_password = self.new_password, None
            self.set_password()
        elif cmd == 0x60:
            n = struct.unpack_from(">H", body)[0]
            salt, B = body[2:2 + n], num(body[4 + n:])
            u, k, x = num(H(raw(self.A, 256), raw(B, 256))), num(H(raw(N, 256), raw(2, 256))), self.secret(salt)
            K = H(raw(pow((B - k * pow(2, x, N)) % N, self.a + u * x, N)))
            mixed = bytes(p ^ q for p, q in zip(H(raw(N)), H(raw(2))))
            self.say(0x52, text(H(mixed, H(self.name), salt, raw(self.A), raw(B), K)))
        elif cmd == 0x03: self.say(0x11, text(b""))
        elif cmd == 0x0A: self.denied = body
        elif cmd == 0x3c:
            size = struct.unpack_from(">I", body)[0]
            names = zstd.decompress(body[4:4 + size])
            count = struct.unpack_from(">I", names)[0]
            at, self.names = 4, []
            sizes = struct.unpack_from(">%dH" % count, names, at)
            at += 2 * count
            for s in sizes:
                self.names.append(names[at:at + s])
                at += s
            if self.media and self.names:
                self.wanted = len(self.names)
                self.say(0x40, struct.pack(">H", len(self.names)) + b"".join(map(text, self.names)))
            else: self.ready()
        elif cmd == 0x38 and self.media:
            bunches, i, n = struct.unpack_from(">HHI", body)
            self.got_media += 1
            if self.got_media == bunches: self.ready()
        elif cmd == 0x34:
            self.pos = [v / 10 for v in struct.unpack_from(">3f", body)]
            self.pitch, self.yaw = struct.unpack_from(">2f", body, 12)
            if self.joined is None: self.joined = time.monotonic() - self.start
        elif cmd == 0x2c:
            # A file that a mod adds later: ask for it. What it is called and what it is for are in the message.
            name = body[24:24 + struct.unpack_from(">H", body, 22)[0]]
            self.pushed[name] = struct.unpack_from(">I", body, 25 + len(name))[0]
            self.say(0x40, struct.pack(">H", 1) + text(name))
        elif cmd == 0x38 and self.pushed:
            # Each of these files is small, so it comes alone and whole.
            name = body[10:10 + struct.unpack_from(">H", body, 8)[0]]
            if name in self.pushed: self.say(0x41, struct.pack(">BI", 1, self.pushed.pop(name)))
        elif cmd == 0x31:
            gone = struct.unpack_from(">H", body)[0]
            for i in struct.unpack_from(">%dH" % gone, body, 2): self.objects.pop(i, None)
            at = 4 + 2 * gone
            for _ in range(struct.unpack_from(">H", body, 2 + 2 * gone)[0]):
                i, size = struct.unpack_from(">HxI", body, at)
                n = struct.unpack_from(">H", body, at + 8)[0]
                self.objects.pop(i, None)
                self.objects[i] = body[at + 10:at + 10 + n].decode()
                at += 7 + size
        elif cmd == 0x20:
            self.blocks += 1
            self.say(0x24, b"\x01" + body[:6], 2)

    def where(self):
        """How most messages tell where the player is."""
        return struct.pack(">3i3i2iIBB", *(round(v * 1000) for v in self.pos), 0, 0, 0, round(self.pitch * 100), round(self.yaw * 100),
                           self.keys, 100, self.range) + b"\x00" + struct.pack(">2f", 0, 0)

    def interact(self, action, thing):
        self.say(0x39, struct.pack(">BH", action, self.item) + long_text(thing) + self.where(), 0)

    def object(self, what):
        """The number of an object with this name."""
        if what.isdigit(): return struct.pack(">H", int(what))
        known = [i for i, name in self.objects.items() if name == what]
        if not known: sys.exit(f"{self.name.decode()} sees no {what}, only {sorted(set(self.objects.values()))}")
        return struct.pack(">H", known[-1])

    def step(self, wait):
        for lane, m in self.net.pump(wait): self.handle(lane, m)
        now = time.monotonic()
        if now > self.next_hello: self.greet()
        if self.pos and now > self.next_pos:
            self.next_pos = now + 0.1
            self.say(0x23, self.where(), 0, False)

    def do(self, words):
        what, rest = words[0], words[1:]
        numbers = lambda: list(map(float, rest))
        node = lambda v: b"\x00\x01" + struct.pack(">6h", *map(int, v))
        if what == "chat": self.say(0x32, wide(" ".join(rest)), 0)
        elif what == "pos":
            v = numbers()
            self.pos = v[:3]
            if len(v) > 3: self.pitch, self.yaw = v[3:]
        elif what == "keys": self.keys = int(rest[0])
        elif what == "item":
            self.item = int(rest[0])
            self.say(0x37, struct.pack(">H", self.item), 0)
        elif what == "enddig": self.interact(2, node(rest))
        elif what == "startdig": self.interact(0, node(rest))
        elif what == "place": self.interact(3, node(rest))
        elif what == "punch": self.interact(0, b"\x00\x02" + self.object(rest[0]))
        elif what == "rightclick": self.interact(3, b"\x00\x02" + self.object(rest[0]))
        elif what == "use": self.interact(4, b"\x00\x00")
        elif what == "second": self.interact(5, b"\x00\x00")
        elif what == "channel":
            name = text(rest[1].encode())
            if rest[0] == "say": self.say(0x19, name + text(" ".join(rest[2:]).encode()), 0)
            else: self.say({"join": 0x17, "leave": 0x18}[rest[0]], name, 0)
        elif what == "password":
            self.password, self.new_password = (p.strip("-").encode() for p in rest)
            self.prove_password()
        elif what == "leave":
            self.leave()
            self.net.closed = True
        elif what == "action": self.say(0x31, " ".join(rest).encode(), 0)
        elif what in ("fields", "node"):
            head = struct.pack(">3h", *map(int, rest[:3])) + text(b"") if what == "node" else text(rest[0].strip("-").encode())
            pairs = [p.split("=", 1) for p in rest[3 if what == "node" else 1:]]
            body = b"".join(text(k.encode()) + long_text(v.replace("%20", " ").encode()) for k, v in pairs)
            self.say(0x3b if what == "node" else 0x3c, head + struct.pack(">H", len(pairs)) + body, 0)
        elif what == "raw":
            data = bytes.fromhex(rest[0])
            self.net.send(0, data)
        else: sys.exit("unknown step: " + what)

    def leave(self): self.net.datagram(0, b"\x00\x03")


def main():
    p = argparse.ArgumentParser()
    for name in ("port", "name", "seconds", "out"): p.add_argument(name)
    p.add_argument("--password", default="")
    p.add_argument("--do", default="")
    p.add_argument("--media", action="store_true")
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--pace", type=float, default=1.0)
    p.add_argument("--tail", type=float, help="leave this many seconds after the last step")
    p.add_argument("--loss", type=float, default=0.0)
    a = p.parse_args()
    script = a.do
    if os.path.exists(script):
        with open(script) as f: script = ";".join(line for line in f.read().splitlines() if not line.startswith("#"))
    steps = []
    for words in filter(None, (s.split() for s in script.split(";"))):
        who = words[:2] if words[0] == "as" else []
        words = words[len(who):]
        if words[0] == "dig": steps += [[*who, "startdig", *words[1:]], ["wait", "1"], [*who, "enddig", *words[1:]]]
        else: steps.append([*who, *words])
    players, records, everybody = {}, [], []

    def enter(name, password):
        times = sum(p.name == name.encode() for p in everybody)
        out = a.out if not players else f"{a.out.removesuffix('.jsonl')}.{name}{f'.{times + 1}' if times else ''}.jsonl"
        records.append(open(out, "w"))
        players[name] = Player(a.host, int(a.port), name, password, a.media, records[-1], a.loss)
        everybody.append(players[name])

    enter(a.name, a.password)
    first, next_step = players[a.name], None
    end = time.monotonic() + float(a.seconds)
    while time.monotonic() < end and not first.net.closed and first.denied is None:
        for player in players.values():
            if not player.net.closed: player.step(0.02 / len(players))
        # Nothing happens until everybody is there.
        if any(player.joined is None and player.denied is None for player in players.values()): continue
        now = time.monotonic()
        if next_step is None: next_step = now + 1
        if steps and now >= next_step:
            step = steps.pop(0)
            if not steps and a.tail is not None: end = min(end, now + a.tail)
            next_step = now + (float(step[1]) if step[0] == "wait" else a.pace)
            player = first
            if step[0] == "as":
                player, step = players[step[1]], step[2:]
            if step[0] == "join":
                # Whoever comes back is a new player with a record of their own.
                enter(step[1], step[2].strip("-") if len(step) > 2 else "")
                next_step = None
            elif step[0] != "wait": player.do(step)
    for player in players.values():
        if not player.net.closed: player.leave()
    for record in records: record.close()
    if steps: print(f"{len(steps)} steps were left, next: {' '.join(steps[0])}")
    for player in everybody:
        print(f"{player.name.decode()} joined after {player.joined and round(player.joined, 2)} s, {player.blocks} blocks, {player.net.bytes} bytes"
              + (f", denied: {player.denied}" if player.denied is not None else "") + (", closed by the server" if player.net.closed else ""))
    return 0 if all(player.joined or player.denied for player in everybody) and not first.denied and not steps else 1


if __name__ == "__main__": sys.exit(main())
