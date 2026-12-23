"""Repeatable two-client Earth forest load route using the LIVE2 adapter."""
import json
import math
import os
import time

import psutil

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def run(game):
    def call(role, method, **args):
        reply = request(game.ports[role], game.token, method, args, 45)
        if not reply.get("ok"):
            raise RuntimeError((method, reply.get("error_code")))
        return reply["result"]

    def camera(role, action):
        result = call(role, "command.execute", line="earth.spectator " + action)["result"]
        assert result["success"], result
        return result.get("details", {})

    def move(role, dx, dy, dz):
        # "earth" establishes a fixed pitch of -0.33 radians.
        c, s = math.cos(.33), math.sin(.33)
        return camera(role, f"move {dx} {dy*c-dz*s} {-dy*s-dz*c}")

    def position(role, x, z, height):
        eye = camera(role, "earth")["camera"]
        at = move(role, x-eye[0], 0, z-eye[2])
        state = move(role, 0, height-at["clearance_m"], 0)
        assert abs(state["clearance_m"]-height) < 1 and state["active"], state

    def connected(role):
        state = call(role, "state.get", kind="automation")["automation"]
        return state["local_player"].get("connected", False)

    for role in "ab":
        game.start(role)
        game.wait(lambda: connected(role), role+" joined", 150)
    data = {"head": game.head, "phases": {}}
    for label, x, z, height in [("edge", 65, 43, 12), ("flight", 0, 35, 150),
                                 ("forest", 2400, -60, 18), ("overview", 0, 900, 700),
                                 ("return", 65, 43, 12)]:
        for role in "ab":
            position(role, x, z, height)
        time.sleep(6)
        for role in "ab":
            camera(role, "timing start")
        if label == "flight":
            for _ in range(40):
                for role in "ab":
                    at = move(role, 60, 0, 0)
                    assert at["clearance_m"] > 0, at
                    move(role, 0, height-at["clearance_m"], 0)
                time.sleep(.12)
        else:
            time.sleep(8)
        phase = {}
        for role in "ab":
            metrics = camera(role, "timing stop")
            assert metrics["frames"] > 2 and connected(role)
            metrics["rss_mib"] = round(psutil.Process(game.processes[role].pid).memory_info().rss / 2**20)
            phase[role] = metrics
        for role in "ab":
            phase[role]["camera"] = camera(role, "status")["camera"]
            call(role, "screenshot.capture", filename=label+".png")
        print(label, phase, flush=True)
        data["phases"][label] = phase
        (game.folder / "forest.json").write_text(json.dumps(data, indent=2))
    # Keep both cameras still to exercise refresh without movement or reconnect.
    def distance(role, value=""):
        result = call(role, "command.execute", line=("render.distance " + value).strip())["result"]
        assert result["success"], result
        return result["details"]

    default = distance("b")
    assert default["meters"] == 1000
    for value, expected in [("100", 100), ("1600", 1600), ("reset", 1000)]:
        settings = distance("a", value)
        assert settings["meters"] == expected and distance("b") == default
        time.sleep(6)
        call("a", "screenshot.capture", filename=f"distance-{value}.png")
        print("distance", settings, flush=True)
    assert distance("a") == default
    game.check()
    for log in game.folder.glob("*/runtime.log"):
        assert "ERROR:" not in log.read_text(errors="replace"), log
    print("FOREST ROUTE PASS", flush=True)


if __name__ == "__main__":
    os.environ.update(DWS_EARTH_MVP="1", DWS_DUEL="1", DWS_EARTH_KART="1")
    os.environ.pop("DWS_EARTH_TEST_START", None)
    preflight(GODOT)
    session = Session(GODOT, True)
    try:
        session.boot()
        run(session)
    finally:
        session.close()
