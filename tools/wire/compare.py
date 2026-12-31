#!/usr/bin/env python3
"""Compares what two servers sent to the same client: compare.py REFERENCE.jsonl OWN.jsonl [--saved-apart] [--acts]

Both files come from client.py. Messages are taken apart, and every difference is named. What has to differ, like times and
random numbers, is left out by name in `VARIES`. Exit code 1 when anything else differs. --saved-apart is for two worlds that were saved at
different moments: how far furnaces are and the weather are left out too. --acts is for the mod `burst`, which says in the
chat when something new begins: then messages about the map are also compared one by one, not only what the client knows in
the end.
"""
import itertools, json, re, struct, sys, zlib
from compression import zstd


class Reader:
    def __init__(self, data): self.data, self.at = data, 0

    def take(self, form):
        v = struct.unpack_from(">" + form, self.data, self.at)
        self.at += struct.calcsize(">" + form)
        return v[0] if len(v) == 1 else list(v)

    def raw(self, n):
        self.at += n
        if self.at > len(self.data): raise struct.error("text beyond the end")
        return self.data[self.at - n:self.at]

    def text(self): return self.raw(self.take("H")).decode("latin1")
    def long(self): return self.raw(self.take("I"))
    def wide(self): return self.raw(2 * self.take("H")).decode("utf-16-be")
    def rest(self): return self.raw(len(self.data) - self.at)
    def left(self): return len(self.data) - self.at


def sound(r): return [r.text(), *r.take("3f")]
def groups(r): return {r.text(): r.take("h") for _ in range(r.take("H"))}


def animation(r):
    kind = r.take("B")
    return [kind, *(r.take("HHf") if kind == 1 else r.take("BBf") if kind == 2 else [])]


def image(r): return [r.text(), animation(r)]


def tile(r):
    t = {"version": r.take("B"), "name": r.text(), "animation": animation(r), "flags": r.take("H")}
    if t["flags"] & 8: t["color"] = r.take("3B")
    if t["flags"] & 16: t["scale"] = r.take("B")
    if t["flags"] & 32: t["align"] = r.take("B")
    return t


def boxes(r): return [[round(v, 4) for v in r.take("6f")] for _ in range(r.take("H"))]


def node_box(r):
    b = {"version": r.take("B"), "type": r.take("B")}
    if b["type"] in (1, 3): b["fixed"] = boxes(r)
    elif b["type"] == 2: b["walls"] = [[round(v, 4) for v in r.take("6f")] for _ in range(3)]
    elif b["type"] == 4: b["connected"] = [boxes(r) for _ in range(15)]
    return b


def capabilities(data):
    if not data: return None
    r = Reader(data)
    c = {"version": r.take("B"), "interval": r.take("f"), "drop": r.take("h"), "groups": {}, "damage": {}}
    for _ in range(r.take("I")):
        name = r.text()
        c["groups"][name] = [r.take("hh"), {r.take("h"): r.take("f") for _ in range(r.take("I"))}]
    for _ in range(r.take("I")):
        name = r.text()
        c["damage"][name] = r.take("h")
    c["uses"] = r.take("H")
    return c


def item(data):
    r = Reader(data)
    d = {"version": r.take("B"), "type": r.take("B"), "name": r.text(), "description": r.text(), "inventory_image": image(r), "wield_image": image(r),
         "wield_scale": r.take("3f"), "stack_max": r.take("h"), "usable": r.take("B"), "liquids_pointable": r.take("B"),
         "tool_capabilities": capabilities(r.raw(r.take("H"))), "groups": groups(r), "prediction": r.text(), "sound_place": sound(r),
         "sound_place_failed": sound(r), "range": r.take("f"), "palette": r.text(), "color": r.take("4B"), "inventory_overlay": image(r),
         "wield_overlay": image(r), "short_description": r.text(), "sound_use": sound(r), "sound_use_air": sound(r)}
    d["place_param2"] = r.take("B") if r.take("B") else None
    d["rotate_vertical"], d["touch"], d["pointabilities"] = r.take("B"), r.take("3B"), r.text()
    d["wear_bar"] = r.rest().hex()
    return d


def node(data):
    r = Reader(data)
    d = {"version": r.take("B"), "name": r.text(), "groups": groups(r), "param_types": r.take("BB"), "drawtype": r.take("B"), "mesh": r.text(),
         "visual_scale": r.take("f")}
    d["tiles"] = [tile(r) for _ in range(r.take("B"))]
    d["overlay_tiles"] = [tile(r) for _ in range(6)]
    d["special_tiles"] = [tile(r) for _ in range(r.take("B"))]
    d["alpha_legacy"], d["color"], d["palette"], d["waving"], d["connect_sides"] = r.take("B"), r.take("3B"), r.text(), r.take("B"), r.take("B")
    d["connects_to"] = sorted(r.take("H") for _ in range(r.take("H")))
    for name in ("post_effect_color=4B leveled=B light_propagates=B sunlight_propagates=B light_source=B ground=B walkable=B pointable=B diggable=B "
                 "climbable=B buildable_to=B rightclickable=B damage=i liquid=B").split():
        name, form = name.split("=")
        d[name] = r.take(form)
    d["flowing"], d["source"] = r.text(), r.text()
    d["viscosity"], d["renewable"], d["range"], d["drowning"], d["floodable"] = r.take("5B")
    d["node_box"], d["selection_box"], d["collision_box"] = node_box(r), node_box(r), node_box(r)
    d["footstep"], d["dig"], d["dug"] = sound(r), sound(r), sound(r)
    d["legacy"], d["dig_prediction"] = r.take("BB"), r.text()
    d["leveled_max"], d["alpha"], d["move_resistance"], d["liquid_physics"], d["shaded"] = r.take("5B")
    d["more"] = r.rest().hex()
    return d


def item_definitions(r):
    r = Reader(zstd.decompress(r.long()))
    out = {"version": r.take("B")}
    for _ in range(r.take("H")):
        d = item(r.raw(r.take("H")))
        out[d["name"]] = d
    out["aliases"] = {r.text(): r.text() for _ in range(r.take("H"))}
    return out


def node_definitions(r):
    r = Reader(zstd.decompress(r.long()))
    out, n = {"version": r.take("B")}, r.take("H")
    r = Reader(r.long())
    for _ in range(n):
        i, d = r.take("H"), node(r.raw(r.take("H")))
        out[d["name"]] = {"id": i, **d}
    return out


def media(r):
    names = Reader(zstd.decompress(r.long()))
    sizes = [names.take("H") for _ in range(names.take("I"))]
    out = {names.raw(n).decode(): None for n in sizes}
    for name in list(out): out[name] = r.raw(20).hex()
    out["remote"] = r.text()
    return out


def lists(data):
    """An inventory by the names of its lists. What is in none of them is kept as "outside"."""
    out, name = {"outside": []}, None
    for line in data.decode("latin1").split("\n"):
        if line.startswith(("List ", "KeepList ")):
            name = line.split(" ")[1]
            out[name] = []
        out[name or "outside"].append(line)
        if line == "EndInventoryList" or line.startswith("KeepList "): name = None
    return out


def metadata(r, anywhere=False):
    if r.take("B") == 0: return {}
    out = {}
    for _ in range(r.take("H")):
        at = tuple(r.take("3h")) if anywhere else r.take("H")
        fields = {}
        for _ in range(r.take("I")):
            name = r.text()
            fields[name] = [r.long().decode("latin1"), r.take("B")]
        start = r.at
        stop = r.data.index(b"EndInventory\n", start) + 13
        out[at] = [fields, lists(r.raw(stop - start))]
    return out


def block(r):
    where = tuple(r.take("3h"))
    stream = zstd.ZstdDecompressor()
    b = Reader(stream.decompress(r.rest()))
    head = {"flags": b.take("B"), "light complete": b.take("H"), "widths": b.take("BB")}
    return where, {**head, "ids": b.raw(8192), "param1": b.raw(4096), "param2": b.raw(4096), "metadata": metadata(b), "tail": stream.unused_data.hex()}


def particles(r):
    """Every particle of a step, each taken for itself."""
    b, out = Reader(zstd.decompress(r.long())), []
    while b.left():
        one = b.long()
        # Up to the node: positions and times, texture, how it moves, animation, glow.
        p = Reader(one)
        p.take("3f3f3f2fB"), p.long(), p.take("2B")
        p.raw({0: 0, 1: 8, 2: 6}[p.take("B")]), p.take("2B")
        # Without a node (127, "ignore") Luanti sends whatever its memory held as the node's turn.
        if p.take("H") == 127: one = one[:p.at] + b"\0" + one[p.at + 1:]
        out.append(one.hex())
    return out


def properties(r):
    p = {"version": r.take("B"), "hp_max": r.take("H"), "physical": r.take("B"), "weight": r.take("I"), "collisionbox": r.take("6f"),
         "selectionbox": r.take("6f"), "pointable": r.take("B"), "visual": r.text(), "visual_size": r.take("3f"),
         "textures": [r.text() for _ in range(r.take("H"))]}
    p["rest"] = r.rest().hex()
    return p


def without_dice(name, message):
    """Dropped items get a size with a random part."""
    if name == "__builtin:item" and message[0] == "properties":
        for k in ("collisionbox", "selectionbox", "visual_size"): message[1][k] = [round(v, 1) for v in message[1][k]]
    return message


NAMES = {0x02: "HELLO", 0x04: "ACCEPT_SUDO_MODE", 0x05: "DENY_SUDO_MODE", 0x0a: "ACCESS_DENIED", 0x2b: "PLAYER_SPEED", 0x2c: "MEDIA_PUSH", 0x36: "FOV",
         0x38: "MEDIA", 0x40: "STOP_SOUND", 0x48: "CAMERA", 0x4f: "SET_SKY", 0x50: "OVERRIDE_DAY_NIGHT_RATIO", 0x52: "EYE_OFFSET",
         0x53: "DELETE_PARTICLESPAWNER", 0x55: "FADE_SOUND", 0x57: "MODCHANNEL_MSG", 0x58: "MODCHANNEL_SIGNAL", 0x5a: "SET_SUN", 0x5b: "SET_MOON",
         0x5c: "SET_STARS", 0x5d: "MOVE_PLAYER_REL", 0x03: "AUTH_ACCEPT", 0x20: "BLOCKDATA", 0x21: "ADDNODE", 0x22: "REMOVENODE", 0x27: "INVENTORY", 0x29: "TIME_OF_DAY",
         0x2a: "CSM_RESTRICTION_FLAGS", 0x2f: "CHAT_MESSAGE", 0x31: "ACTIVE_OBJECT_REMOVE_ADD", 0x32: "ACTIVE_OBJECT_MESSAGES", 0x33: "HP",
         0x34: "MOVE_PLAYER", 0x3a: "NODEDEF", 0x3c: "ANNOUNCE_MEDIA", 0x3d: "ITEMDEF", 0x3f: "PLAY_SOUND", 0x41: "PRIVILEGES",
         0x42: "INVENTORY_FORMSPEC", 0x43: "DETACHED_INVENTORY", 0x44: "SHOW_FORMSPEC", 0x45: "MOVEMENT", 0x47: "ADD_PARTICLESPAWNER",
         0x49: "HUDADD", 0x4a: "HUDRM", 0x4b: "HUDCHANGE", 0x4c: "HUD_SET_FLAGS", 0x4d: "HUD_SET_PARAM", 0x4e: "BREATH", 0x51: "LOCAL_PLAYER_ANIMATIONS",
         0x54: "CLOUD_PARAMS", 0x56: "UPDATE_PLAYER_LIST", 0x59: "NODEMETA_CHANGED", 0x60: "SRP_BYTES_S_B", 0x61: "FORMSPEC_PREPEND",
         0x62: "MINIMAP_MODES", 0x63: "SET_LIGHTING", 0x64: "SPAWN_PARTICLE_BATCH"}
READERS = {
    0x03: lambda r: {"position": r.take("3f"), "seed": r.take("Q"), "step": round(r.take("f"), 5), "ways": r.take("I")},
    0x27: lambda r: {**lists(r.long()), "hand stays still": r.take("B")},
    0x29: lambda r: {"time": r.take("H"), "speed": r.take("f")},
    0x2f: lambda r: {"head": r.take("BB"), "sender": r.wide(), "text": re.sub(r"max lag: [\d.e-]+s", "max lag: *", r.wide()), "clock": r.take("Q")},
    0x34: lambda r: {"position": r.take("3f"), "look": r.take("2f")},
    0x3a: node_definitions, 0x3c: media, 0x3d: item_definitions,
    0x41: lambda r: sorted(r.text() for _ in range(r.take("H"))),
    0x43: lambda r: {"name": r.text(), "kept": r.take("B"), **({"size": r.take("H"), "lists": lists(r.rest())} if r.left() else {})},
    0x38: lambda r: {"part": r.take("2H"), "files": {r.text(): zstd.decompress(r.long()).hex() for _ in range(r.take("I"))}},
    0x59: lambda r: metadata(Reader(zlib.decompress(r.long())), True),
    0x2c: lambda r: {"hash": r.text().encode("latin1").hex(), "name": r.text(), "kept": r.take("B"), "token": r.take("I")},
    0x64: particles,
    0x44: lambda r: {"form": r.long().decode("latin1"), "name": r.text()},
}
# Different from run to run also with the same server. So is the "max lag" in the server's status, which `READERS` blanks.
VARIES = {(0x29, "time"), (0x2c, "token"), (0x2f, "clock")}


def show(v):
    s = repr(v)
    return s if len(s) < 160 else s[:157] + "..."


def differences(a, b, path=""):
    if type(a) is dict and type(b) is dict:
        for k in a:
            if k not in b: yield f"{path}/{k}: only the reference has it: {show(a[k])}"
            else: yield from differences(a[k], b[k], f"{path}/{k}")
        for k in b:
            if k not in a: yield f"{path}/{k}: the reference does not have it: {show(b[k])}"
    elif type(a) is list and type(b) is list:
        for i, (x, y) in enumerate(zip(a, b)): yield from differences(x, y, f"{path}/{i}")
        for i in range(len(b), len(a)): yield f"{path}/{i}: only the reference has it: {show(a[i])}"
        for i in range(len(a), len(b)): yield f"{path}/{i}: the reference does not have it: {show(b[i])}"
    elif a != b:
        if type(a) is bytes and len(a) == len(b):
            n = sum(x != y for x, y in zip(a, b))
            yield f"{path}: {n} of {len(a)} bytes differ"
        else: yield f"{path}: {show(a)} is here {show(b)}"


def load(path):
    out = {"objects": [], "world": []}
    with open(path) as f:
        for line in f:
            m = json.loads(line)
            if m["cmd"] in (0x20, 0x21, 0x22, 0x59): out["world"].append((m["cmd"], bytes.fromhex(m["data"])))
            if m["cmd"] in (0x31, 0x32): out["objects"].append((m["lane"], m["cmd"], bytes.fromhex(m["data"])))
            else: out.setdefault(m["cmd"], []).append((m["lane"], bytes.fromhex(m["data"])))
    return out


def understand(cmd, data):
    if cmd not in READERS or type(data) is not bytes: return data
    r = Reader(data)
    v = READERS[cmd](r)
    if r.left(): v = {"message": v, "more": r.rest().hex()}
    if type(v) is dict: v = {k: x for k, x in v.items() if (cmd, k) not in VARIES}
    return v


def world_of(messages):
    """The blocks that the client has at the end, with every change it was told about later. Its own light around a change
    is not known here, so those blocks have none."""
    out = {}
    for cmd, data in messages:
        r = Reader(data)
        if cmd == 0x20:
            where, b = block(r)
            out[where] = {**b, "ids": bytearray(b["ids"]), "param2": bytearray(b["param2"]), "metadata": dict(b["metadata"])}
            continue
        for x, y, z in metadata(Reader(zlib.decompress(r.long())), True) if cmd == 0x59 else [r.take("3h")]:
            b, i = out.get((x >> 4, y >> 4, z >> 4)), (z & 15) << 8 | (y & 15) << 4 | x & 15
            if b is None: continue
            if cmd == 0x59: b["metadata"][i] = understand(0x59, data)[x, y, z]
            else:
                known, light, turn, keeps = r.take("HBBB") if cmd == 0x21 else (126, 0, 0, 0)
                b["ids"][2 * i:2 * i + 2] = struct.pack(">H", known)
                b["param2"][i], b["param1"] = turn, None
                if not keeps: b["metadata"].pop(i, None)
    for b in out.values():
        b["ids"], b["param2"] = bytes(b["ids"]), bytes(b["param2"])
        # Nodes whose metadata is empty are listed or not.
        b["metadata"] = {i: m for i, m in b["metadata"].items() if m[0] or any(m[1].values())}
    return out


def compare_blocks(a, b):
    both = sorted(set(a) & set(b))
    bad = {}
    for w in both:
        if a[w]["param1"] is None or b[w]["param1"] is None: a[w]["param1"] = b[w]["param1"] = None
        for d in differences(a[w], b[w]): bad.setdefault(d.split(":")[0], []).append((w, d))
    print(f"BLOCKDATA: {len(a)} blocks, here {len(b)}, {len(both)} in both")
    for what, found in bad.items(): print(f"  {len(found)} blocks differ in {what}, first {found[0][0]}: {found[0][1]}")
    return len(bad)


def sounds(side):
    """Sounds without their numbers, sorted. Those that a timer plays again and again count once."""
    if 0x3f not in side: return
    said = sorted((lane, data[4:]) for lane, data in side[0x3f])
    side[0x3f] = [m for i, m in enumerate(said) if i == 0 or m != said[i - 1] or not any(name in m[1] for name in (b"env_sounds_", b"furnace_active"))]


def number_undefined(a, b):
    """Nodes that no mod defines have numbers in the order of a C++ hash table in Luanti. Only which numbers they are has
    to agree, so both sides get them in order of their names."""
    for side in (a, b):
        names = sorted(k for k, v in side.items() if isinstance(v, dict) and v["groups"] == {"dig_immediate": 2} and not v["param_types"][0] and v["id"] > 127)
        ids = sorted(side[k]["id"] for k in names)
        for k, i in zip(names, ids): side[k]["id"] = i


def unfold_inventories(side):
    """`KeepList` stands for what the client already has. Luanti sends some lists again that have not changed, and now and
    then a message in which nothing has. What counts is what the client has after each change."""
    known, out = {}, []
    for lane, data in side.get(0x27, []):
        v = understand(0x27, data)
        still = v.pop("hand stays still")
        for name, lines in v.items():
            if lines == ["KeepList " + name]: v[name] = known.get(name, "never sent")
        if v != known: out.append((lane, {**v, "hand stays still": still}))
        known = v
    if out: side[0x27] = out


COMMANDS = ["properties", "position", "texture modifier", "sprite", "punched", "armor groups", "animation", "bone", "attach", "physics", "",
            "child", "animation speed", "stop animation"]


def objects(side):
    """What the client hears of each object, by name and in order: how it looks when it appears and every change until it is
    gone. Messages that repeat what the client knows do not count. Where it is at what time depends on how long the steps of
    the server take, so places are left out, except where players appear and where the client heard of them last."""
    out, known, names, state, last = {}, {}, {}, {}, {}
    def ends(i):
        if i in last: known[i].append(["last seen at", last.pop(i)])
    def news(i, message):
        # A bone has a name, and there may be several.
        key = (message[0], message[1][:40] if message[0] == "bone" else None)
        if message[0] not in ("punched", "sprite", "animation speed", "stop animation"):
            if state[i].get(key) == message: return False
            state[i][key] = message
        return True
    def said(message):
        cmd, rest = message[0], message[1:]
        # Groups come in the order of a hash table.
        if cmd == 5: return [COMMANDS[cmd], (lambda g: {g.text(): g.take("H") for _ in range(g.take("H"))})(Reader(rest))]
        return [COMMANDS[cmd], (properties(Reader(rest)) if cmd == 0 else rest.hex())] if cmd != 1 else None
    for _, cmd, data in side:
        r = Reader(data)
        if cmd == 0x32:
            while r.left():
                i, data = r.take("H"), r.raw(r.take("H"))
                message = said(data)
                if data[0] == 1 and i in known and known[i][0][2]: last[i] = [round(c / 10) for c in struct.unpack(">3f", data[1:13])]
                # Luanti also sends what a client has not heard of yet, and the client drops it.
                if message and i in known and news(i, without_dice(names[i], message)): known[i].append(message)
            continue
        for _ in range(r.take("H")):
            i = r.take("H")
            ends(i)
            known.pop(i, []).append("gone")
        for _ in range(r.take("H")):
            i, kind = r.take("H"), r.take("B")
            v = Reader(r.long())
            v.take("B")
            name, player, own, place, turned, hp = v.text(), v.take("B"), v.take("H"), v.take("3f"), v.take("3f"), v.take("H")
            all = [without_dice(name, m) for m in (said(v.long()) for _ in range(v.take("B"))) if m]
            names[i], state[i] = name, {}
            for m in all: news(i, m)
            known[i] = [["appears", kind, player, own == i, hp, [round(c / 10) for c in place] if player else None], *all]
            out.setdefault(name, []).append(known[i])
    for i in list(last): ends(i)
    for lives in out.values(): lives[:] = [bones_in_order(life) for life in lives]
    return out


def bones_in_order(life):
    """Bones that change in one step come in the order of a C++ hash table in Luanti, so those next to each other are sorted."""
    out = []
    for is_bone, group in itertools.groupby(life, lambda m: m[0] == "bone"): out += sorted(group) if is_bone else group
    return out


def acts_of(path):
    """What the client was told about the map in each act, which lasts until the next act or scene: changes of nodes and of
    metadata in the order they came, and the blocks that came again."""
    out, act = [], None
    with open(path) as f:
        for line in f:
            m = json.loads(line)
            cmd, data = m["cmd"], bytes.fromhex(m["data"])
            if cmd == 0x2f:
                text = understand(cmd, data)["text"]
                if text.startswith(("act ", "scene ")): act = {"name": text, "changes": [], "blocks": {}}
                if text.startswith("act "): out.append(act)
            elif act is None: continue
            elif cmd in (0x21, 0x22): act["changes"].append([NAMES[cmd], *Reader(data).take("3h"), data[6:].hex()])
            elif cmd == 0x59: act["changes"].append([NAMES[cmd], [[*at, meta] for at, meta in understand(cmd, data).items()]])
            elif cmd == 0x20:
                where, b = block(Reader(data))
                act["blocks"].setdefault(str(where), []).append(b)
    return out


def compare_acts(a, b):
    """The number of acts that differ."""
    if [act["name"] for act in a] != [act["name"] for act in b]:
        print("acts: not the same ones")
        return 1
    failed = 0
    for i, (left, right) in enumerate(zip(a, b)):
        found = [f"{where}: {len(left['blocks'].get(where, []))} times, here {len(right['blocks'].get(where, []))}"
                 for where in sorted({*left["blocks"], *right["blocks"]}) if len(left["blocks"].get(where, [])) != len(right["blocks"].get(where, []))]
        found += differences(left["changes"], right["changes"], "changes")
        for where in left["blocks"]: found += differences(left["blocks"][where][-1:], right["blocks"].get(where, [])[-1:], where)
        if not found: continue
        failed += 1
        print(f"act {i}, {left['name']}: {len(found)} differences")
        for d in found[:6]: print("  " + d)
    print(f"acts: {len(a)}, with {sum(len(act['changes']) for act in a)} messages about changes and {sum(len(v) for act in a for v in act['blocks'].values())} blocks, {failed} differ")
    return failed


def furnaces_apart(side):
    """Leaves out how far furnaces are and what the weather is, for worlds that were saved at different moments."""
    for cmd in (0x54, 0x63): side.pop(cmd, None)
    for metas in side["metadata"].values():
        for fields, _ in metas:
            if "fuel_time" in fields:
                for k in ("fuel_time", "src_time", "timer_elapsed", "infotext", "formspec"): fields.pop(k, None)
    for place, metas in side["metadata"].items(): side["metadata"][place] = [m for i, m in enumerate(metas) if i == 0 or m != metas[i - 1]]
    for b in side["world"].values():
        for fields, _ in b["metadata"].values():
            if "fuel_time" in fields:
                for k in ("fuel_time", "src_time", "timer_elapsed", "infotext", "formspec"): fields.pop(k, None)


def by_place(side):
    """What clients hear of the metadata of each node, without messages that repeat it."""
    out = {}
    for _, data in side.pop(0x59, []):
        for place, meta in understand(0x59, data).items():
            said = out.setdefault(str(place), [])
            if not said or said[-1] != meta: said.append(meta)
    return out


def name_hud(side):
    """Luanti's Lua code adds hearts and bubbles in the order of a Lua table, which is another one in each run. So HUD
    elements go by what they are instead of their number, and messages about them are sorted."""
    elements = {data[:4]: data[4:] for _, data in side.get(0x49, [])}
    for cmd in (0x49, 0x4a, 0x4b):
        if cmd in side: side[cmd] = sorted((lane, elements.get(data[:4], data[:4]) + data[4:]) for lane, data in side[cmd])


def main():
    a, b = load(sys.argv[1]), load(sys.argv[2])
    for side in (a, b):
        name_hud(side)
        unfold_inventories(side)
        sounds(side)
    failed = compare_acts(acts_of(sys.argv[1]), acts_of(sys.argv[2])) if "--acts" in sys.argv else 0
    left, right = objects(a.pop("objects")), objects(b.pop("objects"))
    print("objects: " + (", ".join(f"{len(v)} {k}" for k, v in sorted(left.items())) or "none"))
    found = list(differences(left, right))
    if found: failed += 1
    for d in found[:20]: print("  " + d)
    for side in (a, b):
        side["metadata"], side["world"] = by_place(side), world_of(side["world"])
        if "--saved-apart" in sys.argv: furnaces_apart(side)
    left, right = a.pop("metadata"), b.pop("metadata")
    print(f"metadata: {sum(map(len, left.values()))} changes of {len(left)} nodes")
    found = list(differences(left, right))
    if found: failed += 1
    for d in found[:20]: print("  " + d)
    failed += compare_blocks(a.pop("world"), b.pop("world"))
    for cmd in sorted(set(a) | set(b)):
        name = NAMES.get(cmd, hex(cmd))
        left, right = a.get(cmd, []), b.get(cmd, [])
        if cmd in (0x20, 0x60): continue
        if len(left) != len(right):
            print(f"{name}: {len(left)} messages, here {len(right)}")
            # Sent every five seconds, so the number depends on when the client leaves.
            if cmd != 0x29: failed += 1
        for i, ((lane, x), (own_lane, y)) in enumerate(zip(left, right)):
            u, v = understand(cmd, x), understand(cmd, y)
            if cmd == 0x3a: number_undefined(u, v)
            found = list(differences(u, v))
            if lane != own_lane: found.append(f"lane {lane} is here {own_lane}")
            if found:
                failed += 1
                print(f"{name} {i}: {len(found)} differences")
                for d in found[:12]: print("  " + d)
    print("wire: ok" if not failed else f"wire: {failed} messages differ")
    return 1 if failed else 0


if __name__ == "__main__": sys.exit(main())
