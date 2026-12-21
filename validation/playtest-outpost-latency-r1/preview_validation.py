"""Integration probe for speculative state on a real, unleased Earth worker."""
import argparse
import hashlib
import json
from pathlib import Path
import sqlite3
import time

from tools.spatial_lab.directory import Rejected, require
from tools.spatial_lab.earth import OUTPOST, Worker


def load(root):
    path = Path(root).resolve() / "server-spatial" / "spatial.sqlite"
    with sqlite3.connect(path.as_uri() + "?mode=ro", uri=True) as db:
        ref, blob = db.execute("SELECT ref,blob FROM outpost WHERE id=1").fetchone()
        state = json.loads(db.execute("SELECT state FROM cells WHERE id=?", (OUTPOST,)).fetchone()[0])
    require(state["domain"] == ref == hashlib.sha256(blob.encode()).hexdigest(), "BAD_FIXTURE")
    return ref, blob, {OUTPOST: state}


def deny(proc, op, code, **fields):
    try:
        proc.request(op, **fields)
    except Rejected as exc:
        require(code in str(exc), str(exc))
        print("PASS", code)
        return
    raise RuntimeError("unexpected success " + op)


def check(args):
    old, blob, _ = load(args.old)
    new, newer_blob, group = load(args.new)
    require(new != old, "REQUIRE_DIFFERENT_SNAPSHOTS")
    folder = Path(args.output)
    folder.mkdir(parents=True, exist_ok=False)
    proc = Worker(args.godot, "C", folder, serial=1)
    try:
        proc.wait()
        deny(proc, "outpost_prepare", "OUTPOST_INVALID_PREVIEW", digest=old, blob=newer_blob)
        reply = proc.request("outpost_prepare", digest=old, blob=blob)
        deadline = time.monotonic()+5
        while not reply["ready"] and time.monotonic()<deadline:
            time.sleep(.025)
            reply = proc.request("outpost_prepare", digest=old)
        require(reply["ready"] and reply["digest"] == old, "PREVIEW")
        deny(proc, "outpost_execute", "OUTPOST_FENCED", key=OUTPOST, generation=1, base=old)
        stage = proc.request("stage", cells=group, blob=newer_blob)
        require(stage["digest"] == new and not stage["warmed"] and stage["cells"] == group,
                "STALE_SHADOW")
        print("PASS stale preview required full restore")
        deny(proc, "outpost_install", "OUTPOST_FENCED", key=OUTPOST, generation=2, base=new)
        proc.request("activate", generations={OUTPOST: 2})
        deny(proc, "outpost_install", "OUTPOST_FENCED", key=OUTPOST, generation=1, base=new)
        deny(proc, "outpost_install", "OUTPOST_INSTALL_CORRUPT", key=OUTPOST, generation=2, base=new, digest=old)
        proc.request("retire", generations={OUTPOST: 2})
        deny(proc, "outpost_execute", "OUTPOST_FENCED", key=OUTPOST, generation=2, base=new)
    finally:
        proc.close()
    require(proc.proc.returncode == 0, "WORKER_EXIT")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    for name in ("godot", "output", "old", "new"):
        parser.add_argument("--"+name, required=True)
    check(parser.parse_args())
