"""LIVE.2 on Earth with both regional servers, two clients and station round trips."""
import json
import math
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

    def walk(role, x, z):
        tolerance = .55 if z >= 15 else .2
        for _ in range(12):
            p = pos(role)
            dx, dz = x-p["x"], z-p["z"]
            distance = math.hypot(dx, dz)
            if distance < tolerance:
                return
            dt = max(.32, distance/10)
            call(role, "movement.set", move_x=dx/dt/12, move_z=-dz/dt/12, sprint=True,
                 ttl_ms=round(1000*dt), look_yaw=0, look_pitch=-.25)
            time.sleep(dt + .6)
        p = pos(role)
        assert math.hypot(x-p["x"], z-p["z"]) < tolerance, (role, x, z, p)

    table = {f"item/grip/{tool}/{i}" for tool in ("shovel", "lamp", "crate") for i in (2, 3)}
    chests = {f"item/earth/chest/{i}" for i in range(1, 5)}
    trace = []
    errors = []

    def sample(label):
        for role in "ab":
            state = status(role)
            view = cmd(role, "character.grip")
            visible = sorted(k for k, row in view["items"].items() if row["world"])
            boxes = cmd(role, "fps status")["client"]["chests"]
            pack = cmd(role, "inventory.pack")
            expected = [f"item/player/{role}/{key}" for key in ("shovel", "axe", "p5-mining-tool")]
            assert pack["hotbar"][:3] == expected and pack["selected"] == 1, pack
            row = dict(stage=label, role=role, position=pos(role), region=state["region_id"],
                       crossings=state["seam_crossings"], revision=view["revision"],
                       visible=visible, boxes=boxes, world=cmd(role, "world.items.status"), hotbar=pack["hotbar"], selected=pack["selected"])
            trace.append(row)
            print(label, role, row["region"], row["crossings"], len(boxes), len(visible),
                  row["position"], row["hotbar"][:3], flush=True)
            (game.folder / "roundtrip.json").write_text(json.dumps(dict(head=game.head, trace=trace), indent=2))
            call(role, "screenshot.capture", filename=label + ".png")
            if "outside" not in label:
                assert set(boxes) == chests and table <= set(visible), (role, label, boxes, visible)
                presented = row["world"]["presentation_item_ids"]
                assert chests | table <= set(presented) and len(presented) == len(set(presented)), presented

    for role in "ab":
        game.start(role)
        game.wait(lambda: status(role)["local_player"].get("connected"), role + " joined", 150)
    game.wait(lambda: all((game.folder / r / "range-ready").exists() for r in "ab"), "both ranges ready", 90)
    time.sleep(2)
    sample("initial")
    # Look south from the starting point toward the parked buggy.
    cmd("a", "world.colliders on")
    call("a", "movement.set", look_yaw=math.pi, look_pitch=-.36, ttl_ms=5500)
    cmd("a", "character.camera.toggle")
    game.wait(lambda: cmd("a", "character.camera.status")["view"] == "THIRD_PERSON", "third person")
    time.sleep(.8)
    call("a", "screenshot.capture", filename="body-and-buggy.png")
    cmd("a", "character.camera.toggle")
    game.wait(lambda: cmd("a", "character.camera.status")["view"] == "FIRST_PERSON", "first person")
    time.sleep(.6)
    call("a", "screenshot.capture", filename="buggy.png")
    cmd("a", "world.colliders off")

    for role, x in (("a", -6), ("b", 6)):
        start = pos(role)
        walk(role, x, 15)
        for n in (1, 2):
            walk(role, x, 24)
            for slot in (2, 1):
                cmd(role, f"inventory.hotbar.select {slot}")
                game.wait(lambda: cmd(role, "inventory.pack")["selected"] == slot, f"{role} slot {slot}")
            assert status(role)["seam_crossings"] == 2*n-1
            sample(role + "-outside-" + str(n))
            walk(role, x, 15)
            sample(role + "-inside-" + str(n))
            assert status(role)["seam_crossings"] == 2*n
        walk(role, start["x"], start["z"])
        sample(role + "-back")
    print("EARTH_SEAM_ITEMS_PASS", game.head, flush=True)

    def jump(label, z, height):
        call("a", "movement.set", jump=True, move_z=.23, look_yaw=0, look_pitch=-.55, ttl_ms=870)
        samples = []
        start = time.monotonic()
        while time.monotonic() - start < 1.5:
            samples.append(pos("a"))
            time.sleep(.04)
        end = samples[-1]
        peak = max(p["y"] for p in samples)
        print("jump", label, peak, end, flush=True)
        (game.folder / (label + ".json")).write_text(json.dumps(samples))
        call("a", "screenshot.capture", filename=label + ".png")
        assert abs(end["z"] - z) < .7 and height-.02 <= end["y"] < height+.25, end
        assert 1.1 < peak < 1.35, peak

    def select(slot):
        cmd("a", f"inventory.hotbar.select {slot}")
        game.wait(lambda: cmd("a", "inventory.pack")["selected"] == slot, "selected " + str(slot))

    def lamp():
        walk("a", -3.95, .05)
        select(5)
        p = pos("a")
        x, y, z = -2.45, .4, -1.6
        yaw = math.atan2(p["x"]-x, p["z"]-z)
        pitch = -.6
        for _ in range(3):
            call("a", "movement.set", look_yaw=yaw, look_pitch=pitch, ttl_ms=6500)
            time.sleep(.4)
            eye = cmd("a", "earth.spectator")["camera"]
            pitch = math.atan2(y-eye[1], math.hypot(eye[0]-x, eye[2]-z))
        cmd("a", "player.interact")
        game.wait(lambda: cmd("a", "inventory.pack")["chest"].endswith("/1"), "chest opened after crossings")
        assert cmd("a", "inventory.pack")["external"][:2] == ["item/grip/lamp/4", "item/grip/crate/4"]
        cmd("a", "inventory.pack move external 1 hotbar 4")
        game.wait(lambda: cmd("a", "inventory.pack")["hotbar"][3] == "item/grip/lamp/4", "lamp taken")
        cmd("a", "inventory.toggle")
        game.wait(lambda: not cmd("a", "inventory.pack")["visible"], "chest closed")
        # Aim at open terrain west of the station, outside the route to the chest.
        select(1)
        call("a", "movement.set", look_yaw=1.57, look_pitch=-.72, ttl_ms=6500)
        time.sleep(.7)
        before = cmd("a", "earth.dig")["revision"]
        cmd("a", "player.primary")
        try:
            game.wait(lambda: all(cmd(r, "earth.dig")["revision"] > before for r in "ab"), "fresh cut", 8)
            cuts = [cmd(r, "earth.dig") for r in "ab"]
            assert cuts[0]["geometry"] and cuts[0]["geometry"] == cuts[1]["geometry"]
            print("matched terrain", cuts[0]["geometry"], flush=True)
        except (AssertionError, TimeoutError) as exc:
            errors.append(("dig", repr(exc)))
            print(errors[-1], flush=True)
        select(4)
        call("a", "movement.set", look_yaw=1.57, look_pitch=-.72, ttl_ms=6500)
        time.sleep(.8)
        call("a", "screenshot.capture", filename="light-off.png")
        cmd("a", "player.flashlight.toggle")
        game.wait(lambda: all(cmd(r, "character.grip")["items"]["item/grip/lamp/4"]["lit"] for r in "ab"), "lamp lit")
        time.sleep(1.2)
        call("a", "screenshot.capture", filename="light-on.png")
        cmd("a", "player.flashlight.toggle")
        game.wait(lambda: not cmd("a", "character.grip")["items"]["item/grip/lamp/4"]["lit"], "lamp off")
        select(1)

    try:
        lamp()
    except (AssertionError, TimeoutError) as exc:
        errors.append(("lamp", repr(exc)))
        print(errors[-1], flush=True)
        if cmd("a", "inventory.pack")["visible"]:
            cmd("a", "inventory.toggle")
            game.wait(lambda: not cmd("a", "inventory.pack")["visible"], "backpack closed")
        select(1)
    walk("a", -2.45, -.9)
    cmd("a", "world.colliders on")
    time.sleep(.6)
    call("a", "screenshot.capture", filename="station-colliders.png")
    jump("chest", -1.6, .8)
    walk("a", -2.45, -3.60)
    jump("table", -4.45, .84)
    cmd("a", "world.colliders off")
    game.check()
    print("EARTH_JUMP_PASS", game.head, flush=True)
    # Stay in the clear lane between the chests and the equipment tables.
    walk("a", -2.45, -3)
    walk("a", -1.7, -3)
    walk("b", 0, 0)
    walk("b", 0, -3)
    cmd("b", "inventory.hotbar.select 5")
    game.wait(lambda: cmd("b", "inventory.pack")["selected"] == 5, "empty recipient slot")
    select(4)
    call("a", "movement.set", look_yaw=-math.pi/2, look_pitch=0, ttl_ms=4500)
    call("b", "movement.set", look_yaw=math.pi/2, look_pitch=0, ttl_ms=4500)
    time.sleep(.8)
    for role, other in (("a", "b"), ("b", "a")):
        assert cmd(role, "character.remote.visual")["players"][other]["visible_in_tree"]
        call(role, "screenshot.capture", filename="handoff.png")
    cmd("a", "character.grip give b")
    item_id = "item/grip/lamp/4"
    game.wait(lambda: all(cmd(r, "character.grip")["items"][item_id]["owner"] == "b" for r in "ab"),
              "both clients see lamp transfer to b")
    assert item_id not in cmd("a", "inventory.pack")["hotbar"]
    assert cmd("b", "inventory.pack")["hotbar"].count(item_id) == 1
    game.check()
    assert not errors, errors
    print("EARTH_STATION_ROUNDTRIP_PASS", game.head, flush=True)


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
