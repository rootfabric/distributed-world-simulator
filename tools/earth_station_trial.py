"""Exercise the Earth starting station through the rendered LIVE.2 clients."""
import json
import math
import os
import time

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def run(game, *, check_fleet=False):
    def call(role, method, **params):
        reply = request(game.ports[role], game.token, method, params, 10)
        assert reply.get("ok"), (role, method, reply.get("error_code"))
        return reply["result"]

    def command(line, role="a"):
        result = call(role, "command.execute", line=line)["result"]
        assert result["success"], (role, line, result)
        return result

    def player(role):
        return call(role, "state.get", kind="automation")["automation"]["local_player"]

    def grip(role="a"):
        return command("character.grip", role)["details"]

    def pack():
        return command("inventory.pack")["details"]

    def aim(x, y, z):
        pos = player("a")["position"]
        dx, dz = pos["x"] - x, pos["z"] - z
        pitch = math.atan2(y - 1.75, math.hypot(dx, dz))
        for _ in range(3):
            call("a", "movement.set", look_yaw=math.atan2(dx, dz), look_pitch=pitch, ttl_ms=6000)
            time.sleep(.4)
            eye = command("earth.spectator")["details"]["camera"]
            pitch = math.atan2(y - eye[1], math.hypot(eye[0]-x, eye[2]-z))

    def capture(name):
        call("a", "screenshot.capture", filename=name + ".png")

    def act(line):
        revision = grip()["revision"]
        command(line)

        def done():
            views = [grip(r) for r in "ab"]
            if not all(v["revision"] == revision + 1 for v in views):
                return False
            steps.append([line, revision + 1])
            return True
        game.wait(done, line)

    steps = []
    for role in "ab":
        game.start(role)
        game.wait(lambda: player(role).get("connected"), role + " joined", 130)
    table = [f"item/grip/{kind}/{i}" for i in (2, 3) for kind in ("shovel", "lamp", "crate")]
    for role in "ab":
        def resting():
            items = grip(role)["items"]
            return all(items[key].get("rest") for key in table)
        game.wait(resting, "table rest", 35)
        rows = grip(role)["items"]
        print(role, [rows[k]["mm"] for k in table], flush=True)
        assert all(.83 < rows[key]["height_m"] < 1.04 for key in table)
    if check_fleet:
        for role in "ab":
            fleet = command("earth.kart", role)["details"]["fleet"]
            vehicles = sorted(car["vehicle"] for car in fleet)
            assert vehicles == ["earth/buggy/1", "earth/buggy/2"], (role, vehicles)
            steps.append([role, vehicles])
    aim(0, .8, -3.2)
    capture("station")
    aim(-2.45, .4, -1.6)
    capture("focus")
    act("inventory.hotbar.select 3")
    act("player.interact")
    game.wait(lambda: pack()["visible"], "chest open")
    print(pack(), flush=True)
    assert pack()["chest"].endswith("/1")
    capture("storage")
    act("inventory.pack move external 1 player 11")
    assert pack()["player"][10] == "item/grip/lamp/4"
    act("inventory.pack move player 1 external 3")
    act("inventory.pack drop external 3")
    assert not pack()["external"][2] and not pack()["player"][0]
    act("inventory.pack move player 3 external 4")
    assert pack()["external"][3] == "item/player/a/battery"
    act("inventory.toggle")
    game.wait(lambda: not pack()["chest"] and not pack()["visible"], "closed")
    aim(-2.45, .4, -1.6)
    act("player.primary")
    time.sleep(.75)
    capture("damage")
    act("player.primary")
    loot = "item/grip/crate/4"
    game.wait(lambda: all(grip(r)["items"][loot].get("rest") for r in "ab"), "spill")
    capture("spill")
    for r in "ab":
        rows = grip(r)["items"]
        assert rows[loot]["world"] and rows["item/grip/lamp/4"]["owner"] == "a"
    act("character.grip pickup " + loot)
    assert all(grip(r)["items"][loot]["owner"] == "a" for r in "ab")
    # Walk through the gap left by chest 1 and pick up a thin tabletop tool.
    for _ in range(6):
        p = player("a")["position"]
        dx, dz = -2.45 - p["x"], -2.8 - p["z"]
        if math.hypot(dx, dz) < .22:
            break
        seconds = max(.35, math.hypot(dx, dz) / 5)
        call("a", "movement.set", move_x=dx / seconds / 6, move_z=-dz / seconds / 6,
             ttl_ms=round(1000 * seconds), look_yaw=0, look_pitch=-.15)
        time.sleep(seconds + .6)
    aim(-2.1, .86, -4.22)
    capture("table")
    act("player.interact")
    assert all(grip(r)["items"]["item/grip/shovel/2"]["owner"] == "a" for r in "ab")
    act("inventory.hotbar.select 3")
    def break_fixture(key, coords):
        aim(*coords)
        for i in (1, 2):
            command("player.primary")
            game.wait(lambda: all(command("earth.spectator", r)["details"]["fixture_damage"].get(key) == i
                                  for r in "ab"), key + " hit " + str(i), 8)
            time.sleep(.75)
    break_fixture("sign/1", (-1.87, 1.85, -5.1))
    break_fixture("table/0", (-2.55, .80, -3.94))
    game.wait(lambda: all(grip(r)["items"]["item/grip/lamp/2"]["height_m"] < .18
                          for r in "ab"), "table items fell", 12)
    capture("broken")
    loose = "item/grip/crate/2"
    for i in (1, 2):
        game.wait(lambda: grip()["items"][loose].get("rest"), "settled crate", 15)
        row = grip()["items"][loose]
        assert row["material"] == "aluminum"
        aim(*(v / 1000 for v in row["mm"]))
        act("player.primary")
        if i == 1:
            game.wait(lambda: grip()["items"][loose]["strikes"] == 1, "loose hit")
            time.sleep(.75)
    assert all(loose not in grip(r)["items"] for r in "ab")
    game.check()
    (game.folder / "station.json").write_text(json.dumps(dict(head=game.head, steps=steps), indent=2))
    print("EARTH_STATION_PASS", game.head, flush=True)


if __name__ == "__main__":
    os.environ.pop("DWS_EARTH_TEST_START", None)
    preflight(GODOT)
    os.environ["DWS_EARTH_MVP"] = "1"
    session = Session(GODOT, True)
    try:
        session.boot()
        run(session)
    finally:
        session.close()
