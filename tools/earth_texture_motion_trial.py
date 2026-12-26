"""Capture short, repeatable Earth passes with the shipping spectator and LIVE2."""
import json
import math
import os
import time

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def fly(game):
    game.boot()
    game.start("a")

    def call(method, **params):
        response = request(game.ports["a"], game.token, method, params, 20)
        assert response["ok"], response
        return response["result"]

    def command(line):
        return call("command.execute", line=line)["result"].get("details", {})

    game.wait(lambda: call("state.get", kind="automation")["automation"]["local_player"].get("connected"),
              "joined", 180)
    command("spec on")
    command("time.pause")
    command("lighting.sun.preset noon")
    time.sleep(.6)
    body = command("spec status")["body"]
    samples = {}
    for name, lat, lon, height in [
        ("space", 46, 8, 12000000), ("polar", 80, 8, 3200000),
        ("orbit", 46, 8, 2000000), ("high", 46, 8, 100000),
        ("alps", 46.62, 8.04, 12000), ("remote", 35, 98, 12000),
    ]:
        command(f"spec earth {lat} {lon} {height}")
        time.sleep(.2)
        call("input.pointer_move", x=400, y=300, dx=0, dy=550)
        time.sleep(.35)
        frames = []
        for index in range(10):
            if index > 1:
                command(f"spec move {height * .00065} 0 0")
                time.sleep(.08)
            frames.append(command("spec status"))
            call("screenshot.capture", filename=f"{name}-{index}.png")
        samples[name] = frames
        print(name, frames[0]["view_world"], frames[0]["clearance_m"], frames[0]["forward"], flush=True)
        (game.folder/"texture-motion.json").write_text(json.dumps(samples, indent=2))
        for frame in frames:
            assert math.dist(frame["body"], body) < .01, (name, body, frame["body"])
    for log in game.folder.glob("*/runtime.log"):
        assert "ERROR:" not in log.read_text(errors="replace"), log


if __name__ == "__main__":
    os.environ["DWS_EARTH_MVP"] = "1"
    preflight(GODOT)
    session = Session(GODOT, True)
    try:
        fly(session)
    finally:
        session.close()
