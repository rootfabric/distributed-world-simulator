"""Replicate a private workshop assembly through a regional round trip."""
import json
import math
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def run(game):
    def call(role, method, **params):
        reply = request(game.ports[role], game.token, method, params, 25)
        assert reply["ok"], reply
        return reply["result"]

    def state(role="a"):
        return call(role, "state.get", kind="automation")["automation"]

    def workshop(role, action="status"):
        result = call(role, "command.execute", line="workshop "+action)["result"]
        assert result["success"], result
        return result.get("details", {})

    def edit(role, action, denied=False):
        before = workshop(role)["rev"]
        workshop(role, action)
        game.wait(lambda: not workshop(role)["pending"], action)
        snap = workshop(role)
        assert bool(snap["reason"]) == denied, (action, snap["reason"])
        assert snap["rev"] == before + (not denied)
        game.wait(lambda: workshop("a")["rows"] == workshop("b")["rows"], "same rows")
        return snap["rows"]

    def walk(x, z):
        for _ in range(8):
            p = state()["local_player"]["position"]
            dx, dz = x-p["x"], z-p["z"]
            d = math.hypot(dx, dz)
            if d < .4:
                return
            duration = max(.33, d/10)
            call("a", "movement.set", move_x=dx/duration/12, move_z=-dz/duration/12,
                 sprint=True, ttl_ms=round(duration*1000), look_yaw=0, look_pitch=-.2)
            time.sleep(duration+.55)
        raise AssertionError((x, z, p))

    game.boot()
    for role in "ab":
        game.start(role)
        game.wait(lambda: state(role)["local_player"].get("connected"), role+" joined", 160)
    game.wait(lambda: all((game.folder / r / "range-ready").exists() for r in "ab"), "warmup", 90)
    base = edit("a", "put cube 1200 0 0 0 0")[-1]
    assert base["grid_owner"] == "a"
    attach = f"put cube 1200 50 0 0 {base['id']}"
    edit("b", attach, True)
    rows = edit("a", attach)
    assert rows[-1]["grid_id"] == base["grid_id"]
    start = state()["region_id"]
    walk(-6, 5)
    walk(-6, 23)
    game.wait(lambda: state()["region_id"] != start, "outside", 10)
    assert workshop("a")["rows"] == rows
    walk(-6, 5)
    walk(12, 3)
    game.wait(lambda: state()["region_id"] == start, "returned", 10)
    assert state()["seam_crossings"] == 2
    assert workshop("a")["rows"] == rows
    edit("b", f"take {base['id']}", True)
    restored = edit("a", f"remove {rows[-1]['id']}")
    assert restored[-1] == base
    for log in game.folder.glob("*/runtime.log"):
        assert "SCRIPT ERROR:" not in log.read_text(errors="replace"), log
    (game.folder / "grid1.json").write_text(json.dumps(dict(head=game.head, base=base, crossings=2)))
    print("GRID1_REGIONAL PASS", game.folder, flush=True)


if __name__ == "__main__":
    os.environ.update(DWS_EARTH_MVP="1", DWS_EARTH_WORKSHOP="1", DWS_EARTH_TEST_START="12,0,3",
                      DWS_DUEL="0", DWS_EARTH_KART="0")
    preflight(GODOT)
    session = Session(GODOT, True, True)
    try:
        run(session)
    finally:
        session.close()
