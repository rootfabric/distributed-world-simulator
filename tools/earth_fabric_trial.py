"""Two real avatars. Remove a crate under a lamp, throw it at a wall, undermine it."""
import math


def exercise(game, call, command, capture, walk, look, pos, act, trace):
    def body(r, key="crate"):
        return command(r, "character.grip")["details"]["items"][f"item/grip/{key}/1"]

    def house(r):
        return command(r, "earth.houses")["details"]["buildings"][0]

    def handle(action, owner, key="crate"):
        result = command("a", "character.grip " + action)
        assert result["success"], result

        def done():
            last = command("a", "character.grip")["details"]["last"]
            if last.get("operation_id") != result["operation_id"] or last["status"] == "PENDING":
                return False
            assert last["status"] == "SUCCEEDED", last
            return all(body(r,key)["owner"] == owner and body(r,key)["world"] == (not owner) for r in "ab")

        game.wait(done, action)
        trace.append(dict(action=action, owner=owner))

    def resting(r):
        return body(r).get("rest", False)

    def record(stage):
        rows = [body(r) for r in "ab"]
        print(stage, rows[0], flush=True)
        assert rows[0]["parts"] == 4 and rows[0]["bonds"] == 3 and rows[0]["grams"] == 4000
        assert rows[0]["rest"] and rows[0] == rows[1], rows
        trace.append(dict(stage=stage, crate=rows, lamp=[body(r, "lamp") for r in "ab"]))
        for r in "ab":
            capture(r, stage)
        return rows[0]

    def wait_contact(kind):
        game.wait(lambda: all(body(r).get(kind, 0) > 0 for r in "ab"), kind, 10)
        game.wait(lambda: all(resting(r) for r in "ab"), "both see rest", 25)

    game.wait(lambda: all(resting(r) for r in "ab"), "initial poses")
    record("initial")
    look("a", 0, -.54)
    handle("pickup lamp", "a", "lamp")
    walk("a", -6, -.45)
    look("a", math.atan2(pos("a")["x"]+6, pos("a")["z"]+1.8), -.72)
    handle("drop", "", "lamp")
    wait_contact("other")
    game.wait(lambda: all(body(r, "lamp").get("rest") for r in "ab"), "stationary lamp", 18)
    first = record("stack")
    top = [body(r, "lamp") for r in "ab"]
    print("supported", top[0], flush=True)
    assert top[0] == top[1] and top[0]["other"] > 0 and top[0]["height_m"] > .30
    dx = first["mm"][0]*.001 - pos("a")["x"]
    dz = first["mm"][2]*.001 - pos("a")["z"]
    look("a", math.atan2(-dx, -dz), -.55)
    handle("pickup crate", "a")
    game.wait(lambda: all(body(r, "lamp")["height_m"] < .06 and body(r, "lamp")["rest"]
                          for r in "ab"), "removing support wakes lamp", 18)
    fallen = [body(r, "lamp") for r in "ab"]
    assert fallen[0] == fallen[1] and fallen[0]["ground"] > 0
    trace.append(dict(stage="unsupported", lamp=fallen))
    capture("a", "unsupported")
    walk("b", -4, 0)
    look("b", 0, -.64)
    walk("a", -5, -6.34)
    look("a", 0, -.2)
    handle("throw", "")
    wait_contact("wall")
    second = record("wall")
    look("b", 0, -.64)
    act("b", "pickup shovel", "b")
    assert second["ground"] > 0
    walk("a", -1.6, -6.34)
    look("a", 1.06, -.38)
    x, _, z = (n*.001 for n in second["mm"])
    walk("b", x, -5.45)
    dx, dz = x-pos("b")["x"], min(z, -7.68)-pos("b")["z"]
    look("b", math.atan2(-dx, -dz), -math.atan2(1.55, math.hypot(dx, dz)+.35))
    for down in (True, False):
        call("b", "input.pointer_button", x=472, y=265, button="left", pressed=down)
    game.wait(lambda: all(house(r)["moving"] > 0 for r in "ab"), "wall falling", 8)
    capture("a", "falling")
    game.wait(lambda: all(house(r)["phase"] == 0 for r in "ab"), "structure resting", 50)
    print("post excavation", body("a"), flush=True)
    wait_contact("debris")
    final = record("debris")
    assert final["mm"] != second["mm"] and final["q"] != second["q"]
    assert house("a") == house("b") and house("a")["undermined"] > 0
    trace.append(dict(house=[house(r) for r in "ab"]))
    assert [e["role"] for e in game.earth.events if e["event"] == "earth_cut"] == ["B"]
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
        assert "ERROR:" not in log.read_text(encoding="utf-8", errors="replace"), log
    print("EARTH_FABRIC PASS", flush=True)
