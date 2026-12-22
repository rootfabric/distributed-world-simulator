"""Real shovel input. Compare decoded building poses, terrain and a loose item."""
import time


def exercise(game, call, command, capture, walk, look, pos, act, trace):
    def lamp(r):
        return command(r, "character.grip")["details"]["items"]["item/grip/lamp/1"]

    def brick(r):
        return command(r, "earth.houses")["details"]["buildings"][0]

    def soil(r):
        return command(r, "earth.dig")["details"]

    def click(rev):
        for pressed in (True, False):
            call("a", "input.pointer_button", x=472, y=265, button="left", pressed=pressed)
        game.wait(lambda: all(soil(r)["revision"] == rev for r in "ab"), "cut replicated")
        terrain = [soil(r) for r in "ab"]
        print("cut", rev, terrain[0]["last"], flush=True)
        assert terrain[0]["geometry"] == terrain[1]["geometry"]
        trace.append(dict(cut=rev, terrain=terrain))

    def record(label):
        rows = [brick(r) for r in "ab"]
        print(label, rows, flush=True)
        assert rows[0] == rows[1], rows
        for r in "ab":
            capture(r, label)
        trace.append(dict(support=label, buildings=rows, players=[pos(r) for r in "ab"]))
        return rows[0]

    def settled():
        rows = [brick(r) for r in "ab"]
        return rows[0] == rows[1] and rows[0]["phase"] == 0 and rows[0]["moving"] == 0

    act("a", "pickup shovel", "a")
    before = [lamp(r) for r in "ab"]
    print("lamp", before, flush=True)
    look("a", 0, -.64)
    click(1)
    # Rigid bodies can roll and rock after landing. Compare the final
    # authoritative contact, not two different ticks of that motion.
    game.wait(lambda: all(lamp(r).get("rest") and lamp(r)["height_m"] < -.25 for r in "ab"),
              "lamp resting on edited terrain", 18)
    after = [lamp(r) for r in "ab"]
    assert after[0]["mm"] == after[1]["mm"] and after[0]["q"] == after[1]["q"]
    print("lamp after", after, flush=True)
    for old, new in zip(before, after):
        assert not new["falling"] and new["world"] and not new["owner"]
        assert new["height_m"] < old["height_m"] - .3
    assert abs(after[0]["height_m"] - after[1]["height_m"]) < .01
    trace.append(dict(lamp_before=before, lamp_after=after))
    capture("a", "lamp")
    walk("a", -3.3, 0)
    walk("a", -3.3, -5.9)
    walk("a", -5, -5.9)
    walk("b", -1.65, -5.9)
    look("b", 1.02, -.35)
    look("a", 0, -.61)
    assert record("before")["removed"] == 0
    click(2)
    game.wait(lambda: all(brick(r)["moving"] > 0 for r in "ab"), "falling on both", 6)
    capture("b", "falling")
    game.wait(settled, "settled after excavation", 45)
    first = record("undercut")
    assert first["undermined"] > 0 and first["lowest_m"] < -.12 and first["hits"] == 0
    look("a", 0, -.77)
    click(3)
    game.wait(lambda: all(brick(r)["reactivated"] > first["reactivated"] for r in "ab"),
              "settled rubble reactivated", 6)
    game.wait(settled, "settled deeper", 45)
    second = record("deeper")
    assert second["lowest_m"] < first["lowest_m"] - .1 and second["digest"] != first["digest"]
    cuts = [e for e in game.earth.events if e["event"] == "earth_cut"]
    assert [e["role"] for e in cuts] == ["B"] * 3
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
        assert "ERROR:" not in log.read_text(encoding="utf-8", errors="replace"), log
    print("EARTH_SUPPORT PASS", flush=True)
