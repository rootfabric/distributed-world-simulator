"""Exercise the shared hill through the same live input as both players."""
import re
import time
import sys

sys.stdout.reconfigure(encoding="utf-8")


def exercise(game, call, command, capture, walk, look, pos, act, trace):
    def state(role):
        return command(role, "hill info")["details"]

    def expect(version):
        def done():
            a, b = [state(r) for r in "ab"]
            if a["revision"] != version or a != b:
                return False
            trace.append(a)
            return True
        try:
            game.wait(done, f"hill revision {version}", 12)
        finally:
            print(state("a"),flush=True)
        return state("a")

    def click(role):
        for pressed in (True, False):
            call(role, "input.pointer_button", x=472, y=265, button="left", pressed=pressed)

    initial = expect(0)
    act("a", "pickup shovel", "a")
    look("a", 1.05, .05)
    capture("a", "approach")
    walk("a", -16, 0)
    look("a", .6, .12)
    capture("a", "doors")
    walk("a", -16, -14.4)
    # The room sign at (-18, -9.55) reaches into the old approach at
    # head height. Enter through the centre, then turn to the firing spot.
    walk("b", -16, 0)
    walk("b", -16, -11.5)
    walk("b", -17.3, -13.8)
    look("b", -.35, .05)
    look("a", 0, -.12)
    print("feet",pos("a"),pos("b"),flush=True)
    capture("a","pillar")
    click("a")
    opened = expect(1)
    assert opened["bodies"] > 1 and opened["mass"] > 1000 and opened["geometry"] != initial["geometry"]
    poses = command("b","hill bodies")["details"]["poses"]
    time.sleep(1.7)
    assert poses != command("b","hill bodies")["details"]["poses"]
    for r in "ab":
        capture(r, "rubble")
    assert command("a","reset hill 1")["success"]
    assert expect(2)["geometry"] == initial["geometry"]
    # Player B takes the pickaxe without taking A's shovel.
    for pressed in (True,False):
        call("b", "input.key", key="9", pressed=pressed)
    look("b", -.21, .34)
    for rev in range(3,6):
        time.sleep(.8)
        click("b")
        impact = expect(rev)
        assert impact["cracks"] and not impact["bodies"]
    capture("b","cracks")
    command("a","reset hill")
    assert expect(6)["geometry"] == initial["geometry"]
    walk("a", -16, -6)
    walk("a", -40, -6)
    walk("a", -40, -14.2)
    look("a", 0, -.43)
    assert command("a","hill ram")["success"]
    assert expect(7)["packed"] > 0
    time.sleep(.8)
    click("a")
    dug = expect(8)
    assert dug["accounts"]
    time.sleep(1.1)
    look("a",0,-.65)
    assert command("a","hill fill")["success"]
    assert expect(9)["accounts"] != dug["accounts"]
    assert command("a","reset hill")["success"]
    assert expect(10)["geometry"] == initial["geometry"]
    try:
        command("b","hill gravity zero")
    except RuntimeError as exc:
        assert exc.args == (("b", "command.execute", "RESET_DENIED"),), exc
    else:
        raise AssertionError("player B changed operator gravity")
    for rev, (mode, acceleration) in enumerate([("moon",1.62), ("asteroid",.001), ("zero",0.), ("earth",9.81)],11):
        time.sleep(.85)
        assert command("a", "hill gravity "+mode)["success"]
        assert expect(rev)["gravity"] == acceleration
    apron(game, call, command, capture, walk, look, pos, trace)
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
        assert "ERROR:" not in log.read_text(encoding="utf-8",errors="replace"), log
    server = (game.folder/"server"/"runtime.log").read_text(encoding="utf-8",errors="replace")
    assert re.search(r"rock_contacts=[1-9]",server), "no contact between rocks"
    print("EARTH_HILL PASS",flush=True)


def apron(game, call, command, capture, walk, look, pos, trace):
    """Join a planetary cut to a second cut on the hill side of the old seam."""
    def terrain(role):
        return command(role, "earth.dig")["details"]

    def hill(role):
        return command(role, "hill info")["details"]

    def click():
        for pressed in (True, False):
            call("a", "input.pointer_button", x=472, y=265, button="left", pressed=pressed)

    walk("a", pos("a")["x"], -5.85)
    walk("a", -34, -5.85)
    look("a", -1.02, -.27)
    capture("a", "apron")
    original = terrain("a")["revision"]
    version = hill("a")["revision"]
    look("a", 0, -.81)
    click()
    game.wait(lambda: all(terrain(r)["revision"] == original+1 for r in "ab"), "planet side", 12)
    assert terrain("a")["geometry"] == terrain("b")["geometry"]
    first = hill("a")
    assert first["revision"] == version
    time.sleep(.9)
    look("a", 0, -.526)
    capture("a", "before_join")
    click()
    game.wait(lambda: all(hill(r)["revision"] == version+1 for r in "ab"), "hill side", 12)
    second = hill("a")
    assert second == hill("b") and second["geometry"] != first["geometry"]
    assert second["accounts"] != first["accounts"]
    assert terrain("a")["geometry"] == terrain("b")["geometry"]
    trace.append(dict(apron=second, planet=terrain("a")))
    print("joined", pos("a"), terrain("a")["last"], second["last"], flush=True)
    time.sleep(.5)
    capture("a", "joined")
