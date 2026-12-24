"""Repeatable two-client Earth forest load route using the LIVE2 adapter."""
import argparse
import json
import math
import os
import time

import psutil

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def run(game, stream_m=None, plants=False):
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
    if stream_m is not None:
        def settle(role, label):
            start = time.perf_counter()
            samples = []
            while True:
                state = camera(role, "forest")
                elapsed = round(time.perf_counter() - start, 3)
                samples.append(dict(t=elapsed, **state))
                if (len(samples) > 1 and state["frame"] > samples[0]["frame"]
                        and not state["pending"] and state["loaded"]):
                    break
                assert elapsed < 60, (label, state)
                time.sleep(.06)
            detailed = next(s["t"] for s in samples if not s["detail"])
            print(label, "pending", samples[0]["pending"], "detail_s", detailed,
                  "all_s", elapsed, "loaded", state["loaded"], flush=True)
            return samples

        role = "a"
        setting = call(role, "command.execute", line=f"render.distance {stream_m}")["result"]
        assert setting["success"] and setting["details"]["meters"] == stream_m
        position(role, 0, 35, 150)
        data = {"head":game.head, "start":settle(role, "start")}
        camera(role, "timing start")
        route = []
        start = time.perf_counter()
        for step in range(40):
            at = move(role, 60, 0, 0)
            move(role, 0, 150-at["clearance_m"], 0)
            time.sleep(.10)
            route.append(dict(step=step, t=time.perf_counter()-start, **camera(role, "forest")))
        data["route"] = route
        data["flight"] = settle(role, "flight")
        data["timing"] = camera(role, "timing stop")
        print("flight", round(route[-1]["t"], 2), "s, detail pending",
              sum(bool(s["detail"]) for s in route), "/ 40", data["timing"], flush=True)
        for label, dx, dz, height in [("descent", 0, -95, 18), ("return", -2335, 103, 12)]:
            camera(role, "timing start")
            at = move(role, dx, 0, dz)
            target = move(role, 0, height-at["clearance_m"], 0)
            assert abs(target["clearance_m"]-height) < 1
            data[label] = settle(role, label)
            data[label+"_timing"] = camera(role, "timing stop")
            call(role, "screenshot.capture", filename=label+".png")
        assert all(connected(r) for r in "ab")
        (game.folder / "stream.json").write_text(json.dumps(data, indent=2))
        game.check()
        for log in game.folder.glob("*/runtime.log"):
            assert "ERROR:" not in log.read_text(errors="replace"), log
        print("STREAM PASS", flush=True)
        return
    if plants:
        # Both clients reach the same stand before the standard flight route.
        for label, x, z, height in [("treeline", 42, -137, 6), ("blades", 38, -156, 1.6),
                                    ("stand", 82, -150, 3), ("crowns", 78, -141, 11),
                                    ("margin", -38, -163, 3), ("glade", -65, -105, 46)]:
            for role in "ab":
                position(role, x, z, height)
            time.sleep(1)
            for role in "ab":
                game.wait(lambda: not camera(role, "forest")["pending"], label + " " + role, 60)
                call(role, "screenshot.capture", filename=label+".png")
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
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--plants", action="store_true", help="also capture near trees and grass")
    mode.add_argument("--stream", nargs="?", type=int, const=1000, metavar="METERS",
                        help="measure spectator LOD backlog during flight and after stopping")
    args = parser.parse_args()
    os.environ.update(DWS_EARTH_MVP="1", DWS_DUEL="1", DWS_EARTH_KART="1")
    os.environ.pop("DWS_EARTH_TEST_START", None)
    preflight(GODOT)
    session = Session(GODOT, True)
    try:
        session.boot()
        run(session, args.stream, args.plants)
    finally:
        session.close()
