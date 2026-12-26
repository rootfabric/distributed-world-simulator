"""Exercise the Earth grid terminal and the driver seat using normal LIVE.2 GUI input."""
import json
import math
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "tools"))
from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def run(game):
    def call(method, role="a", **params):
        response = request(game.ports[role], game.token, method, params, 45)
        assert response.get("ok"), response
        return response["result"]

    def command(line, role="a"):
        row = call("command.execute", role, line=line)["result"]
        assert row["success"], row
        return row["details"]

    def car(role="a"):
        return command("earth.kart", role)["fleet"][0]

    def player(role="a"):
        return call("state.get", role, kind="automation")["automation"]["local_player"]

    def tap(key, ctrl=False):
        for pressed in (True, False):
            call("input.key", key=key, ctrl=ctrl, pressed=pressed)
        time.sleep(.15)

    def click(x, y):
        for pressed in (True, False):
            call("input.pointer_button", x=x, y=y, canvas=True, button="left", pressed=pressed)
        time.sleep(.25)

    def aim(x, y, z):
        pos = player()["position"]
        dx, dz = pos["x"]-x, pos["z"]-z
        pitch = math.atan2(y-1.75, math.hypot(dx, dz))
        for _ in range(3):
            call("movement.set", look_yaw=math.atan2(dx, dz), look_pitch=pitch, ttl_ms=6000)
            time.sleep(.5)
            eye = command("earth.spectator")["camera"]
            pitch = math.atan2(y-eye[1], math.hypot(eye[0]-x, eye[2]-z))

    def capture(stage):
        call("screenshot.capture", filename=stage+".png")
        row = command("earth.grid")
        cars = {r: car(r) for r in "ab"}
        results[stage] = {"terminal": row, "cars": cars}
        trace.write_text(json.dumps(results, indent=2, ensure_ascii=False), encoding="utf-8")
        print(stage, row, cars["a"]["server"], flush=True)
        return row

    def inspect(stage, part):
        tap("TAB")
        game.wait(lambda: command("earth.grid").get("terminal"), "open "+stage, 6)
        row = capture(stage)
        assert row["id"] == "earth/buggy/1" and row["tab"] == 0 and row["part"] == part, row
        assert row["blocks"] > 0 and row["devices"] >= 4, row

    def close():
        tap("TAB")
        game.wait(lambda: not command("earth.grid").get("terminal"), "closed", 6)

    def sync(name, enabled):
        def confirmed():
            rows = [car(r) for r in "ab"]
            ui = command("earth.grid")
            return (ui["name"] == name and ui["enabled"] is enabled
                    and all(c["grid_name"] == name and c["grid_enabled"] is enabled for c in rows)
                    and rows[0]["grid_revision"] == rows[1]["grid_revision"])
        game.wait(confirmed, f"replicated {name} enabled={enabled}")

    def drive(seconds):
        call("input.key", key="W", pressed=True)
        try:
            time.sleep(seconds)
        finally:
            call("input.key", key="W", pressed=False)

    game.boot()
    for role in "ab":
        game.start(role)
        game.wait(lambda: player(role).get("connected"), role+" joined", 160)
    game.wait(lambda: all((game.folder/r/"range-ready").exists() for r in "ab"), "warmup", 90)
    game.wait(lambda: all(car(r)["serial"] for r in "ab"), "cars", 35)
    trace = game.folder/"grid-controls.json"
    results = {"head": game.head}
    try:
        # Default parking position: wheels face +X. The near side is the left side.
        start = car()["server"]
        x, z = start["x"], start["z"]
        aim(x+.87, .435, z-.88)
        inspect("wheel", "wheel_front_l")
        click(250, 236)
        game.wait(lambda: command("earth.grid").get("part") == "", "selected root")
        close()
        # Below the seat, the exposed chassis side should select the grid itself.
        aim(x, .40, z-.50)
        inspect("frame", "")
        close()

        # Reproduce the driver's obstruction: release the initially selected
        # shovel towards the wheels and let the regional worker settle it.
        shovel = "item/player/a/shovel"
        assert command("inventory.pack")["hotbar"][0] == shovel
        call("movement.set", look_yaw=3.13793, look_pitch=0.0, ttl_ms=4000)
        time.sleep(.8)
        tap("G")
        game.wait(lambda: not command("inventory.pack")["hotbar"][0], "empty hands")

        def tool():
            return command("character.grip status")["items"][shovel]

        game.wait(lambda: tool()["world"] and tool()["rest"], "shovel landed")
        results["shovel"] = dropped = tool()
        print("shovel", dropped, flush=True)
        px, _, pz = dropped["mm"]
        assert abs(px/1000-x) < .5 and abs(pz/1000-z) < 1.1, dropped
        capture("shovel_at_wheel")
        tap("E")
        game.wait(lambda: car()["mine"] and car("b")["driver"] == "a", "seated")
        inspect("driver", "")
        click(920, 305)
        tap("A", ctrl=True)
        for char in "ROVER":
            tap(char)
        click(1360, 305)
        sync("rover", True)
        capture("renamed")
        click(850, 755)
        sync("rover", False)
        capture("disabled")
        close()
        before = car()
        drive(1.0)
        capture("blocked")
        after = car()
        assert after["ack"] > before["ack"] and after["mine"], after
        assert abs(after["server"]["s"]) < .01 and after["travel_m"] < .05, after
        assert abs(after["server"]["q"]-before["server"]["q"]) < .01, after

        inspect("driver_off", "")
        click(850, 755)
        sync("rover", True)
        close()
        drive(.65)
        capture("accelerating")
        call("input.key", key="SPACE", pressed=True)
        try:
            game.wait(lambda: abs(car()["server"]["s"]) < .01, "braked", 10)
        finally:
            call("input.key", key="SPACE", pressed=False)
        game.wait(lambda: all(car(r)["server"]["x"] > x+.3 for r in "ab"), "motion on both clients", 8)
        results["shovel_after_drive"] = tool()
        print("shovel after drive", results["shovel_after_drive"], flush=True)
        capture("stopped")
        assert car()["server"]["q"] < after["server"]["q"] and car()["mine"], car()
    except Exception:
        capture("failure")
        raise
    for log in game.folder.glob("*/runtime.log"):
        assert "ERROR:" not in log.read_text(errors="replace"), log
    print("GRID CONTROLS LIVE PASS", flush=True)


if __name__ == "__main__":
    os.environ.update(DWS_EARTH_SURFACE="drain 20260726", DWS_EARTH_MVP="1",
                      DWS_DUEL="1", DWS_EARTH_KART="1", DWS_KART_START="")
    preflight(GODOT)
    game = Session(GODOT, True, True)
    try:
        run(game)
    finally:
        game.close()
