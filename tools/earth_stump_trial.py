"""LIVE.2 on Earth with both regional servers, two clients and tree felling."""
import json
import os
import time

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def run(game):
    def call(role, method, **params):
        reply = request(game.ports[role], game.token, method, params, 45)
        assert reply.get("ok"), (role, method, reply.get("error_code"))
        return reply["result"]

    def cmd(role, line):
        result = call(role, "command.execute", line=line)["result"]
        assert result["success"], (role, line, result)
        return result.get("details", result.get("v0_p1", {}))

    def status(role):
        return call(role, "state.get", kind="automation")["automation"]

    def pos(role):
        return status(role)["local_player"]["position"]

    for role in "ab":
        game.start(role)
        game.wait(lambda: status(role)["local_player"].get("connected"), role + " joined", 150)
    game.wait(lambda: all((game.folder / r / "range-ready").exists() for r in "ab"), "both ranges ready", 90)
    time.sleep(2)
    cmd("a", "inventory.hotbar.select 2")
    game.wait(lambda: cmd("a", "earth.houses")["axe"], "axe equipped")
    cmd("a", "tp forest")
    game.wait(lambda: abs(pos("a")["z"]) > 25, "forest reached", 25)
    print("position",pos("a"),flush=True)
    cmd("a", "world.colliders on")
    call("a", "movement.set", look_yaw=0, look_pitch=-.14, ttl_ms=8500)
    time.sleep(2)
    call("a", "screenshot.capture", filename="trunk.png")
    stem = "tree/4/-12"
    for attempt in range(6):
        cmd("a", "player.primary")
        time.sleep(1)
        view = cmd("a", "earth.houses")
        print(attempt, view["swing"], list(view["wood"]), flush=True)
        if stem in view["wood"] or stem + "/root" in view["wood"] and stem+"/notch" not in view["wood"]:
            break
    def cut(role):
        parts = cmd(role, "earth.houses")["wood"]
        return stem + "/root" in parts and stem + "/notch" not in parts
    game.wait(lambda: all(cut(r) for r in "ab"), "both clients show stump", 15)
    call("a", "movement.set", look_yaw=0, look_pitch=-.45, ttl_ms=4500)
    time.sleep(1)
    call("a", "screenshot.capture", filename="stump.png")
    data = {"head":game.head, "session":game.folder.name, "wood":{r:cmd(r,"earth.houses")["wood"] for r in "ab"}}
    game.check()
    assert all("ERROR:" not in f.read_text(errors="replace") for f in game.folder.glob("*/runtime.log"))
    (game.folder/"stump.json").write_text(json.dumps(data,indent=2))
    print("EARTH_STUMP_PASS", game.head, flush=True)


if __name__ == "__main__":
    os.environ.pop("DWS_EARTH_TEST_START", None)
    os.environ.update(DWS_EARTH_MVP="1", DWS_DUEL="1", DWS_EARTH_KART="1",
                      DWS_EARTH_SURFACE="drain 20260726")
    preflight(GODOT)
    session = Session(GODOT, test=True, regional=True)
    try:
        session.boot()
        run(session)
    finally:
        session.close()
