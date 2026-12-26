"""Check two regional clients at the adjacent Earth buggies via LIVE.2."""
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
    def call(role, method, **params):
        response = request(game.ports[role], game.token, method, params, 45)
        assert response.get("ok"), response
        return response["result"]

    def car(role):
        row = call(role, "command.execute", line="earth.kart")["result"]
        assert row["success"], row
        return row["details"]["fleet"]["ab".index(role)]

    def player(role):
        return call(role, "state.get", kind="automation")["automation"]["local_player"]

    game.boot()
    for role in "ab":
        game.start(role)
        game.wait(lambda: player(role).get("connected"), role+" joined", 160)
    game.wait(lambda: all((game.folder / r / "range-ready").exists() for r in "ab"), "warmup", 90)
    game.wait(lambda: all(car(r)["serial"] for r in "ab"), "cars", 35)
    results = {"head": game.head}
    for role in "ab":
        initial = player(role)["position"]
        vehicle = car(role)
        c = vehicle["server"]
        assert abs(initial["x"]-c["x"]) < .15 and c["z"]-initial["z"] > 1.7, (initial, c)
        call(role, "movement.set", look_yaw=math.pi, look_pitch=-.45, ttl_ms=4000)
        time.sleep(.7)
        for pressed in (True, False):
            call(role, "input.key", key="G", pressed=pressed, alt=True)
        def selected():
            return call(role, "command.execute", line="earth.grid")["result"]["details"]

        time.sleep(.8)
        for pitch in (-.62, -.32, -.75, -.18):
            if selected()["id"] == vehicle["vehicle"]:
                break
            call(role, "movement.set", look_yaw=math.pi, look_pitch=pitch, ttl_ms=4000)
            time.sleep(.65)
        assert selected()["id"] == vehicle["vehicle"], (role, selected(), vehicle["vehicle"])
        for revision, key in enumerate(("1","2"), 1):
            for pressed in (True, False):
                call(role, "input.key", key=key, pressed=pressed, alt=True)
            time.sleep(1)
            print("build", role, selected(), car(role).get("sockets"), flush=True)
            call(role, "screenshot.capture", filename="mount"+key+".png")
            game.wait(lambda: selected().get("revision") == revision, "mount "+key, 8)
        for peer in "ab":
            fleet = call(peer, "command.execute", line="earth.kart")["result"]["details"]["fleet"]
            row = fleet["ab".index(role)]
            assert row["grid_owner"] == role and "chest" in row["sockets"] and len(row["sockets"]) == 2, row
        call(role, "screenshot.capture", filename="grid.png")
        if role == "a":
            def tap(key):
                for pressed in (True, False):
                    call(role, "input.key", key=key, pressed=pressed, alt=True)
                time.sleep(.35)

            def pack():
                return call(role, "command.execute", line="inventory.pack")["result"]["details"]

            def move(src, dst):
                result = call(role, "command.execute", line=f"inventory.pack move {src} 1 {dst} 1")["result"]
                assert result["success"], result

            if selected()["slot"] == "left":
                tap("LEFT")
            print("cargo selection", selected(), flush=True)
            assert selected()["slot"] == "chest"
            call(role, "screenshot.capture", filename="chest.png")
            tap("E")
            game.wait(lambda: pack()["visible"] and pack()["chest"] == "container/earth/buggy/1", "open cargo")
            shovel = pack()["hotbar"][0]
            before = car(role)["mass_kg"]
            move("hotbar", "external")
            time.sleep(1.5)
            print("cargo", shovel, pack(), before, car(role)["mass_kg"], car(role)["grid_revision"], flush=True)
            call(role, "screenshot.capture", filename="cargo-check.png")
            game.wait(lambda: pack()["external"][0] == shovel, "hotbar to chest")
            game.wait(lambda: car(role)["mass_kg"] > before, "cargo mass")
            call(role, "screenshot.capture", filename="cargo.png")
            move("external", "hotbar")
            game.wait(lambda: pack()["hotbar"][0] == shovel and car(role)["mass_kg"] == before, "unload")
            call(role, "command.execute", line="inventory.toggle")
            game.wait(lambda: not pack()["chest"] and not pack()["visible"], "closed")
            tap("G")
            if selected()["slot"] == "left":
                tap("LEFT")
            assert selected()["slot"] == "chest", selected()
            tap("3")
            game.wait(lambda: car(role)["sockets"] == ["left"], "remove empty chest")
        call(role, "movement.set", move_z=-1, look_yaw=0, look_pitch=-.15, ttl_ms=1500)
        time.sleep(2)
        final = player(role)["position"]
        current = car(role)["server"]
        results[role] = dict(initial=initial, final=final, car=c, current=current)
        print(role, results[role], flush=True)
        assert initial["z"]+.15 < final["z"] < min(c["z"],current["z"])-.45, results[role]
        assert abs(c["z"]-current["z"]) < .05, results[role]
    (game.folder / "grid.json").write_text(json.dumps(results, indent=2))
    for log in game.folder.glob("*/runtime.log"):
        assert "SCRIPT ERROR:" not in log.read_text(errors="replace"), log
    print("GRID LIVE PASS", flush=True)


if __name__ == "__main__":
    os.environ.update(DWS_EARTH_SURFACE="drain 20260726", DWS_EARTH_MVP="1",
                      DWS_DUEL="1", DWS_EARTH_KART="1", DWS_KART_START="46.6191642863617,8.03921158387069")
    preflight(GODOT)
    game = Session(GODOT, True, True)
    try:
        run(game)
    finally:
        game.close()
