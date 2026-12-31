#!/usr/bin/env python3
"""Installs bluanti as a service in a folder of its own and sees whether it survives what happens in production.

check.py GAME PORT      needs a systemd that runs services of users
"""
import json, os, shutil, signal, sqlite3, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
UNIT = "bluanti-check@trial.service"
failed = 0


def expect(what, fine, detail=""):
    global failed
    print(f"{'ok  ' if fine else 'FAIL'} {what}{'' if fine or not detail else f': {detail}'}", flush=True)
    failed += not fine


def run(*args, **more): return subprocess.run([str(a) for a in args], capture_output=True, text=True, **more)


def systemctl(*args): return run("systemctl", "--user", *args)


def shown(what): return systemctl("show", UNIT, "-P", what).stdout.strip()


def wait_until(test, seconds):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if test(): return True
        time.sleep(0.2)
    return False


def blocks(world):
    """Every saved block with its data."""
    db = sqlite3.connect(f"{(world / 'map.sqlite').as_uri()}?mode=ro", uri=True, timeout=10)
    try: return {tuple(r[:3]): r[3] for r in db.execute("SELECT x, y, z, data FROM blocks")}
    finally: db.close()


def main():
    game, port = Path(sys.argv[1]).resolve(), sys.argv[2]
    root = Path(tempfile.mkdtemp(prefix="bluanti-check-", dir=os.environ.get("BLUANTI_CACHE", Path.home() / ".cache/luanti-ref")))
    units = Path(os.environ["XDG_RUNTIME_DIR"]) / "systemd/user"
    world = root / "data/worlds/trial"

    def ctl(*args): return run(HERE / "bluantictl", "--root", root, *args)

    def join(seconds, name="guest", password="sesame"):
        done = run(sys.executable, HERE.parent / "wire/client.py", port, name, seconds, root / "wire.jsonl", "--password", password)
        return done.returncode == 0 and "joined after" in done.stdout and "closed by the server" not in done.stdout, done.stdout + done.stderr

    try:
        done = ctl("install")
        expect("a build is installed", done.returncode == 0, done.stderr)
        done = ctl("create", "trial", "--game", game, "--port", port)
        expect("a server is prepared", done.returncode == 0, done.stderr)
        expect("a second one with the same name is refused", ctl("create", "trial", "--game", game).returncode == 1)
        expect("a name that is a path is refused", ctl("backup", "../trial").returncode == 1)
        # A shorter patience than in production, so that the check does not take a minute.
        (units / f"{UNIT}.d").mkdir(parents=True)
        (units / f"{UNIT}.d/check.conf").write_text("[Service]\nWatchdogSec=11\nRestartSec=1\n")
        systemctl("daemon-reload")

        done = systemctl("start", UNIT)
        expect("it starts", done.returncode == 0 and shown("ActiveState") == "active", done.stderr)
        fine, said = join(1, "nobody", "")
        expect("a player without a password is refused", not fine, said)
        fine, said = join(3)
        expect("a player joins as soon as systemd says that it is ready", fine, said)
        status = Path(f"/proc/{shown('MainPID')}/status").read_text()
        expect("it cannot get more rights, and system calls are filtered", "NoNewPrivs:\t1" in status and "Seccomp:\t2" in status)

        env = dict(os.environ, **dict(line.split("=", 1) for line in (root / "conf/trial/service.env").read_text().splitlines()))
        (root / "data/secret").write_text("x")
        look = "\n".join(["import os, sys", "def can(path, how):", "    try: os.close(os.open(path, how)); return True", "    except OSError: return False",
                          "print([can(p, os.O_RDONLY) for p in sys.argv[1:4]] + [can(p, os.O_WRONLY) for p in sys.argv[1:]])"])
        done = run(root / "lib/current/start", "trial", "/usr/bin/python3", "-I", "-c", look, world / "world.mt", root / "conf/trial/server.conf", root / "data/secret", root / "lib/current/share/defaults.conf", env=env)
        expect("it can change its world, read its settings, and reach nothing else", done.stdout.strip() == "[True, True, False, True, False, False, False]", done.stdout + done.stderr)

        done = ctl("backup", "trial")
        expect("a backup is made while it runs", done.returncode == 0, done.stderr)
        done = ctl("restore", "trial")
        expect("restoring is refused while it runs", done.returncode == 1 and "stop the server" in done.stderr, done.stderr)

        # A program that holds the map for longer than Luanti would wait.
        holder = sqlite3.connect(world / "map.sqlite", isolation_level=None)
        holder.execute("BEGIN")
        holder.execute("SELECT count(*) FROM blocks").fetchone()
        fine, said = join(9)
        expect("it goes on while another program has the map locked", fine and shown("NRestarts") == "0", said)
        held = len(blocks(world))
        holder.execute("COMMIT")
        holder.close()
        expect("what had to wait is saved after that", wait_until(lambda: len(blocks(world)) > held + 100, 8), f"{len(blocks(world))} blocks, before {held}")
        saved = blocks(world)

        before = shown("MainPID")
        os.kill(int(before), signal.SIGKILL)
        expect("it is started again after a crash", wait_until(lambda: shown("ActiveState") == "active" and shown("MainPID") not in ("0", before), 20))
        expect("the crash took nothing that was saved", saved.keys() <= blocks(world).keys())
        fine, said = join(2)
        expect("players can join again", fine, said)
        before = shown("MainPID")
        os.kill(int(before), signal.SIGSTOP)
        expect("it is started again when it hangs", wait_until(lambda: shown("ActiveState") == "active" and shown("MainPID") not in ("0", before), 40))

        done = systemctl("stop", UNIT)
        expect("it stops in order", done.returncode == 0 and shown("Result") == "success", shown("Result"))
        db = sqlite3.connect(world / "map.sqlite")
        expect("the map is whole", db.execute("PRAGMA integrity_check").fetchone()[0] == "ok")
        db.close()
        done = ctl("backup", "trial")
        expect("a backup is made while it is off", done.returncode == 0, done.stderr)
        want = blocks(world)

        db = sqlite3.connect(world / "map.sqlite")
        with db: db.execute("DELETE FROM blocks")
        db.close()
        done = ctl("restore", "trial")
        got = blocks(world)
        expect("the world comes back from the backup", done.returncode == 0 and got == want and len(want) > 100, f"{done.stderr} {len(got)} blocks, before {len(want)}")
        expect("the world before that is kept", len(list(world.parent.glob("trial.before-*"))) == 1)
        done = systemctl("start", UNIT)
        fine, said = join(2)
        expect("a player joins the restored world with the old password", done.returncode == 0 and fine, done.stderr + said)

        newest = sorted((root / "data/backups/trial").glob("2*"))[-1]
        shared = [f for f in json.loads((newest / "backup.json").read_text())["files"] if (newest / f).stat().st_nlink > 1]
        expect("files that did not change are stored once", len(shared) > 0)
        path = newest / "map.sqlite"
        with open(path, "r+b") as f:
            f.seek(path.stat().st_size // 2)
            byte = f.read(1)
            f.seek(-1, os.SEEK_CUR)
            f.write(bytes([byte[0] ^ 1]))
        systemctl("stop", UNIT)
        done = ctl("restore", "trial")
        expect("a damaged backup is refused and the world stays", done.returncode == 1 and "map.sqlite is not as it was" in done.stderr and world.is_dir(), done.stderr)

        first = (root / "lib/current").resolve()
        time.sleep(1)
        done = ctl("install")
        expect("a new build takes over", done.returncode == 0 and (root / "lib/current").resolve() != first, done.stderr)
        done = ctl("rollback")
        expect("the build before can be used again", done.returncode == 0 and (root / "lib/current").resolve() == first and systemctl("start", UNIT).returncode == 0, done.stderr)
    finally:
        if failed: print(run("journalctl", "--user", "-u", UNIT, "-n", "40", "--no-pager", "-o", "cat").stdout)
        systemctl("stop", UNIT)
        systemctl("reset-failed", UNIT)
        for unit in units.glob("bluanti-check*"): shutil.rmtree(unit) if unit.is_dir() else unit.unlink()
        systemctl("daemon-reload")
        shutil.rmtree(root)
    print("service: ok" if not failed else f"service: {failed} failed")
    return failed != 0


if __name__ == "__main__": sys.exit(main())
