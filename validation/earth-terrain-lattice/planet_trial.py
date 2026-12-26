"""LIVE2 regression: consecutive landings through M3 B -> A -> A -> B."""
import json
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request

SHOVEL = "item/grip/shovel/1"
SITES = [
    ("moon", 0, 180), ("moon", 35.264, 45),
    ("earth", -41, 174), ("earth", 46, 8), ("earth", 32, 102),
    ("moon", 0, 0),
]


def exercise(game):
    def call(method, role="a", **data):
        response = request(game.ports[role], game.token, method, data, 45)
        assert response["ok"], response.get("error_code")
        return response["result"]

    def command(line):
        result = call("command.execute", line=line)["result"]
        assert result.get("success", True), result
        return result.get("details", result)

    def capture(name):
        time.sleep(.42)
        call("screenshot.capture", filename=name + ".png")

    def player(role="a"):
        return call("state.get", role, kind="automation")["automation"]["local_player"]

    def aim(pitch):
        call("movement.set", look_yaw=0., look_pitch=pitch, ttl_ms=1000)
        time.sleep(.65)

    def act(action):
        sent = command("character.grip " + action)

        def done():
            info = command("character.grip")
            last = info["last"]
            if last.get("operation_id") != sent["operation_id"] or last["status"] == "PENDING":
                return False
            assert last["status"] == "SUCCEEDED", last
            return info["items"][SHOVEL]["owner"] == ("" if action == "drop" else "a")

        game.wait(done, action)

    for role in "ab":
        game.start(role)
        game.wait(lambda: player(role)["connected"], role + " joined", 130)
    time.sleep(2)
    aim(-.8)
    act("pickup " + SHOVEL)
    trace = []
    for body, lat, lon in SITES:
        name = f"{body}_{lat}_{lon}"
        print(name, flush=True)
        command(f"spec {body} {lat} {lon} 3")
        time.sleep(1.0)  # Let streaming settle after an intercontinental jump.
        capture(name + "_spec")
        command("spec move 0.2 0 0")
        capture(name + "_spec_step")
        command("spec move -0.2 0 0")
        capture(name + "_spec_back")
        camera = command("spec status")
        assert camera["view_world"] == body and camera["active"], camera
        previous = camera["teleport"].get("serial")
        command("tp")
        game.wait(lambda: command("spec status")["teleport"].get("serial") != previous, "arrival", 10)
        time.sleep(2.4)
        status = command("spec status")
        assert status["player_world"] == body and not status["active"] and not status["teleport"].get("error"), status
        before = player()["position"]
        call("movement.set", move_x=0., move_z=.55, look_yaw=0., look_pitch=-.52, ttl_ms=650)
        time.sleep(1.2)
        after = player()["position"]
        assert .25 < before["z"] - after["z"] < 4., (before, after)
        aim(-.78)
        act("drop")
        time.sleep(1.4)
        capture(name + "_drop")
        item = command("character.grip")["items"][SHOVEL]
        assert item["world"] and not item["owner"], item
        act("pickup " + SHOVEL)
        trace.append(dict(site=name, before=before, after=after, drop=item, teleport=status["teleport"]))
        (game.folder / "planet.json").write_text(json.dumps(dict(head=game.head, trace=trace), indent=2))
    for log in game.folder.glob("*/runtime.log"):
        text = log.read_text(errors="replace")
        assert "ERROR:" not in text and "PERSISTENCE_FATAL" not in text, log
    print("PLANET TRIAL PASS", flush=True)


if __name__ == "__main__":
    os.environ.update(DWS_EARTH_MVP="1", DWS_DUEL="0", DWS_EARTH_KART="0")
    preflight(GODOT)
    session = Session(GODOT, test=True, regional=True)
    try:
        session.boot()
        exercise(session)
    finally:
        session.close()

