"""Regional LIVE.2 route through the east boundary to grove cell (11, -10)."""
import json
import math
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "tools"))
from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request

# Two vehicles start facing each other at x=66,76. The second reverses out of
# the range toward a trunk, verified by Grove.Builder at x=89.734, z=-133.871.
STATION = "46.6191642863617,8.03921158387069"


def run(game):
    results = {"head": game.head, "station": STATION}

    def call(role, method, **params):
        response = request(game.ports[role], game.token, method, params, 45)
        assert response.get("ok"), response
        return response["result"]

    def command(role, line):
        row = call(role, "command.execute", line=line)["result"]
        assert row["success"], (role, line, row)
        return row

    def car(role):
        return command(role, "earth.kart")["details"]["fleet"][1]

    def state(role):
        return call(role, "state.get", kind="automation")["automation"]

    def key(name, pressed):
        call("b", "input.key", key=name, pressed=pressed)

    def interact():
        key("E", True)
        key("E", False)

    def aim(x, pitch):
        call("a", "movement.set", look_yaw=math.atan2(66-x, -1.85), look_pitch=pitch, ttl_ms=5500)
        time.sleep(.55)

    def save(stage):
        results[stage] = {}
        for role in "ab":
            c = car(role)
            p = state(role)
            results[stage][role] = dict(car=c, player=p["local_player"], region=p["region_id"])
            print(stage, role, c["driver"], c["server"], p["local_player"]["position"], c["note"], flush=True)
            call(role, "screenshot.capture", filename=stage+".png")
        (game.folder / "vehicle.json").write_text(json.dumps(results, indent=2))

    game.boot()
    for role in "ab":
        game.start(role)
        game.wait(lambda: state(role)["local_player"].get("connected"), role+" joined", 160)
    game.wait(lambda: all((game.folder / r / "range-ready").exists() for r in "ab"), "warmup", 90)
    game.wait(lambda: all(car(r)["serial"] for r in "ab"), "cars", 35)
    command("a", "world.colliders on")
    command("b", "inventory.hotbar.select 4")
    aim(66, -.42)
    save("ready")
    aim(76, -.09)
    interact()
    game.wait(lambda: car("b")["mine"], "driver", 8)
    save("seat")
    key("S", True)
    try:
        game.wait(lambda: car("b")["server"]["x"] > 77.8, "travel", 12)
        results["request"] = car("b")
        print("exit requested at", results["request"]["server"], flush=True)
        interact()
    finally:
        key("S", False)
    game.wait(lambda: not car("b")["mine"], "left", 5)
    save("coast")
    aim(89.734, -.05)
    game.wait(lambda: all(abs(car(r)["server"]["s"]) < .01 and car(r)["server"]["x"] > 87
                          for r in "ab"), "both clients confirm stop", 30)
    time.sleep(.7)
    save("tree")
    for role in "ab":
        c = results["tree"][role]["car"]
        assert not c["driver"] and 87 < c["server"]["x"] < 89.734 and abs(c["server"]["s"]) < .01, c
    assert results["request"]["server"]["s"] < -1
    assert results["tree"]["b"]["car"]["server"]["x"] > results["request"]["server"]["x"] + 1
    assert results["coast"]["b"]["player"]["position"]["x"] < 80.25
    # Follow the car across the boundary on foot, then reclaim its seat.
    for _ in range(6):
        p = state("b")["local_player"]["position"]
        c = car("b")["server"]
        dx, dz = c["x"]-p["x"], c["z"]-1.65-p["z"]
        if math.hypot(dx, dz) < .45:
            break
        duration = max(.4, math.hypot(dx, dz)/9)
        call("b", "movement.set", move_x=dx/duration/12, move_z=-dz/duration/12,
             sprint=True, ttl_ms=round(duration*1000), look_yaw=0, look_pitch=-.15)
        time.sleep(duration+.6)
    save("approach")
    assert results["approach"]["b"]["player"]["position"]["x"] > 80.25
    interact()
    time.sleep(1)
    save("reenter")
    assert all(results["reenter"][r]["car"]["driver"] == "b" for r in "ab")
    for log in game.folder.glob("*/runtime.log"):
        assert "ERROR:" not in log.read_text(errors="replace"), log
    print("EARTH_VEHICLE_TREE_PASS", flush=True)


if __name__ == "__main__":
    os.environ.update(DWS_EARTH_SURFACE="drain 20260726", DWS_EARTH_MVP="1",
                      DWS_DUEL="1", DWS_EARTH_KART="1", DWS_KART_START=STATION)
    preflight(GODOT)
    game = Session(GODOT, True, True)
    try:
        run(game)
    finally:
        game.close()
