"""Replay an Earth spectator descent through the normal LIVE2 client."""
import json
import os
import time

from earth_mvp import Session, GODOT, preflight
from live2.live2_automation_client import request


def run():
    preflight(GODOT)
    os.environ.update(DWS_EARTH_MVP="1", DWS_EARTH_KART="0", DWS_DUEL="0",
                      DWS_EARTH_SURFACE="drain 20260726")
    os.environ.pop("DWS_EARTH_TEST_START", None)
    game = Session(GODOT, True)

    def call(method, **params):
        reply = request(game.ports["a"], game.token, method, params, 45)
        if not reply["ok"]:
            raise RuntimeError(reply.get("error_code"))
        return reply["result"]

    def command(line):
        return call("command.execute", line=line)["result"]["details"]

    try:
        game.boot()
        game.start("a")
        game.wait(lambda: call("state.get", kind="automation")["automation"]["local_player"]["connected"],
                  "joined", 140)
        trace = []
        for height in (480, 140, 48, 16, 5, 2):
            camera = command(f"earth.spectator earth 46.584031766 8.02379994 {height}")
            time.sleep(1.2)
            info = command("surface")
            assert info["key"] == "drain 20260726"
            assert abs(camera["clearance_m"] - height) < .01
            print(height, info, flush=True)
            trace.append(dict(height=height, info=info, camera=camera["camera"]))
            call("screenshot.capture", filename=f"cliff-{height}.png")
        for pressed in (True, False):
            call("input.key", key="F2", pressed=pressed)
        game.wait(lambda: not command("earth.spectator status")["active"], "F2 accepted")
        game.wait(lambda: abs(command("earth.dig")["local_y"]) < .01, "standing on rock")
        call("screenshot.capture", filename="landed.png")
        for log in game.folder.glob("*/runtime.log"):
            assert "ERROR:" not in log.read_text(encoding="utf-8", errors="replace"), log
        (game.folder / "cliff.json").write_text(json.dumps(dict(head=game.head, samples=trace)))
    finally:
        game.close()


if __name__ == "__main__":
    run()
