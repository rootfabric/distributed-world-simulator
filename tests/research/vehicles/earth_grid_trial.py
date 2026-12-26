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
    def command(line, role="a"):
        result = call(role, "command.execute", line=line)["result"]
        assert result["success"], result
        return result.get("details", {})

    def selected():
        return command("earth.grid")

    def pack():
        return command("inventory.pack")

    def tap(key, alt=True):
        for pressed in (True, False):
            call("a", "input.key", key=key, alt=alt, pressed=pressed)
        time.sleep(.65)

    def aim(x, y, z):
        pos = player("a")["position"]
        dx, dz = pos["x"]-x, pos["z"]-z
        pitch = math.atan2(y-1.75, math.hypot(dx, dz))
        for _ in range(3):
            call("a", "movement.set", look_yaw=math.atan2(dx, dz), look_pitch=pitch, ttl_ms=6000)
            time.sleep(.5)
            eye = command("earth.spectator")["camera"]
            pitch = math.atan2(y-eye[1], math.hypot(eye[0]-x, eye[2]-z))
        if not selected()["visible"]:
            tap("G")

    def move_to_bar(item, slot):
        command("inventory.toggle")
        game.wait(lambda: pack()["visible"], "inventory")
        index = pack()["player"].index(item)+1
        command(f"inventory.pack move player {index} hotbar {slot}")
        game.wait(lambda: pack()["hotbar"][slot-1] == item, item)
        command("inventory.toggle")
        game.wait(lambda: not pack()["visible"], "closed")

    def place(slot, item, support, revision, rotate=False):
        tap(str(slot), False)
        game.wait(lambda: selected().get("item") == item, "active part")
        if rotate:
            tap("R", False)
        preview = selected()
        print("preview", preview, flush=True)
        assert preview["placement"].get("support") == support, preview
        call("a", "screenshot.capture", filename=f"preview-{revision}.png")
        for pressed in (True, False):
            call("a", "input.pointer_button", x=500, y=360, button="left", pressed=pressed)
        for role in "ab":
            def synced():
                row = command("earth.kart", role)["fleet"][0]
                return (row["grid_owner"] == "a" and row["grid_revision"] == revision
                        and f"p{revision}" in row["sockets"])
            game.wait(synced, f"{role} mount {revision}")
        call("a", "screenshot.capture", filename=f"mounted-{revision}.png")

    results = {"head": game.head}
    chest = "item/earth/chest/1"
    block = "item/player/a/mount-bases"
    cid = "container/earth/station/1"
    aim(-2.45, .4, -1.6)
    assert selected()["id"] == chest, selected()
    tap("F")
    game.wait(lambda: chest in pack()["player"], "pack station chest")
    move_to_bar(chest, 5)
    move_to_bar(block, 6)
    aim(-6, .8, 1.85)
    place(5, chest, "battery", 1, True)
    game.wait(lambda: selected().get("container") == cid, "mounted chest")
    tap("E")
    game.wait(lambda: pack()["chest"] == cid, "open cargo")
    cargo = pack()["external"]
    assert all(cargo[:2]) and not cargo[2], cargo
    cargo[2] = pack()["hotbar"][0]
    before = car("a")["mass_kg"]
    command("inventory.pack move hotbar 1 external 3")
    game.wait(lambda: pack()["external"] == cargo, "cargo slots")
    game.wait(lambda: car("a")["mass_kg"] > before, "cargo mass")
    results["cargo"] = [cargo, before, car("a")["mass_kg"]]
    call("a", "screenshot.capture", filename="cargo.png")
    command("inventory.toggle")
    game.wait(lambda: not pack()["visible"], "close cargo")
    aim(-4.05, .72, 1.85)
    place(6, block, "nose", 3)
    tap("1", False)
    aim(-6, 1.2, 1.85)
    assert selected()["part"] == chest, selected()
    tap("3")
    game.wait(lambda: chest in pack()["player"] and car("a")["sockets"] == ["p3"], "loaded detach")
    move_to_bar(chest, 5)
    aim(-6, .8, 1.85)
    place(5, chest, "battery", 5)
    game.wait(lambda: selected().get("container") == cid, "reinstalled chest")
    tap("E")
    game.wait(lambda: pack()["chest"] == cid and pack()["external"] == cargo, "unchanged cargo")
    command("inventory.toggle")
    game.wait(lambda: not pack()["visible"] and not pack()["chest"] and not pack()["pending"], "close")
    # Let the close acknowledgement and its neutral movement frame settle.
    time.sleep(2)
    for role in "ab":
        initial = player(role)["position"]
        c = car(role)["server"]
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
                      DWS_DUEL="1", DWS_EARTH_KART="1", DWS_KART_START="")
    preflight(GODOT)
    game = Session(GODOT, True, True)
    try:
        run(game)
    finally:
        game.close()
