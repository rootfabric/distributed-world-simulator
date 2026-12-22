"""Replay a copy of the local range excavation with two ordinary LIVE2 clients."""
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import sys
import time

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tools"))
from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def fingerprint(src):
    return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in src.glob("*.v1")}


def replay(game):
    source = ROOT / "artifacts/earth-voxel-world-v1"
    before = fingerprint(source)
    assert before
    folder = game.folder / "excavation"
    shutil.copytree(source, folder)
    revisions = sum(p.stat().st_size // 6 for p in folder.glob("*.v1"))

    def call(r, method, **params):
        response = request(game.ports[r], game.token, method, params, 10)
        assert response["ok"], response.get("error_code")
        return response["result"]

    def command(r, line):
        return call(r, "command.execute", line=line)["result"]["details"]

    def player(r):
        return call(r, "state.get", kind="automation")["automation"]["local_player"]

    def house(r):
        return command(r, "earth.houses")["buildings"][0]

    def walk(r, x, z, yaw, pitch):
        for _ in range(6):
            p = player(r)["position"]
            dx, dz = x - p["x"], z - p["z"]
            dist = math.hypot(dx, dz)
            if dist < .23:
                break
            seconds = max(.3, dist / 9)
            call(r, "movement.set", move_x=dx / seconds / 12, move_z=-dz / seconds / 12,
                 sprint=True, ttl_ms=round(1000 * seconds), look_yaw=0, look_pitch=-.2)
            time.sleep(seconds + .7)
        print(r, player(r)["position"], flush=True)
        call(r, "movement.set", look_yaw=yaw, look_pitch=pitch, ttl_ms=9000)
        time.sleep(.7)

    def capture(stage, hits):
        def ready():
            a, b = house("a"), house("b")
            return a == b and a["hits"] == hits and a["phase"] == 0 and a["undermined"] > 0
        game.wait(ready, stage, 70)
        buildings = [house(r) for r in "ab"]
        terrain = [command(r, "earth.dig") for r in "ab"]
        print(stage, buildings[0], flush=True)
        assert buildings[0]["lowest_m"] < -.2
        assert terrain[0]["geometry"] == terrain[1]["geometry"]
        assert all(t["revision"] == revisions for t in terrain)
        for r in "ab":
            call(r, "screenshot.capture", filename=stage + ".png")
        return dict(stage=stage, buildings=buildings, terrain=terrain)

    game.boot()
    for r in "ab":
        game.start(r)
        game.wait(lambda: player(r).get("connected"), r + " joined", 150)
    walk("a", -5.25, -4.9, .22, -.32)
    walk("b", -1.25, -6.35, 1.03, -.38)
    trace = [capture("restored", 0)]
    walk("b", -1.65, -10.85, math.pi / 2, -.22)
    for down in (True, False):
        call("b", "input.pointer_button", x=472, y=265, button="left", pressed=down)
    trace.append(capture("after-pick", 1))
    assert trace[0]["buildings"][0]["digest"] != trace[1]["buildings"][0]["digest"]
    assert before == fingerprint(source) == fingerprint(folder)
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder / "spatial").glob("*.log")):
        assert "ERROR:" not in log.read_text(encoding="utf-8", errors="replace"), log
    result = dict(head=game.head, passed=True, pages=before, trace=trace, events=game.earth.events)
    (game.folder / "trial.json").write_text(json.dumps(result, indent=2))
    print("RANGE_RESTORE PASS", flush=True)


if __name__ == "__main__":
    preflight(GODOT)
    os.environ.pop("DWS_EARTH_TEST_START", None)
    os.environ["DWS_EARTH_MVP"] = "1"
    session = Session(GODOT, True)
    try:
        replay(session)
    finally:
        session.close()
