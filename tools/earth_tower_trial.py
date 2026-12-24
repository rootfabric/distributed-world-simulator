"""Live Earth controls only. Observe the same M3 collapse on both clients."""
import math
import time


def exercise(game, call, command, capture, walk, look, pos, trace):
    def state(role):
        return command(role, "earth.houses")["details"]

    def ready():
        for role in "ab":
            view = state(role)
            if view["pending_meshes"]:
                return False
            row = view["buildings"][3:]
            if [s.get("material") for s in row] != ["stone", "concrete", "steel"]:
                return False
        return True

    def fire(number,site=3,joules=43008):
        try:
            call("a", "input.pointer_button", x=472, y=265, button="left", pressed=True)
        finally:
            call("a", "input.pointer_button", x=472, y=265, button="left", pressed=False)
        game.wait(lambda: all(state(r)["impact"].get("id")==number for r in "ab"), "impact", 25)
        impacts = [state(r)["impact"] for r in "ab"]
        print(impacts, flush=True)
        trace.append(dict(impacts=impacts))
        assert all(i["site"]==site and i["joules"]==joules for i in impacts)

    def same(n,site=3):
        views = [state(r) for r in "ab"]
        if any(v["pending_meshes"] for v in views):
            return False
        rows = [v["buildings"][site] for v in views]
        if rows[0]!=rows[1] or rows[0]["hits"]!=n or rows[0]["phase"]:
            return False
        assert rows[0]["packed"]>0 and rows[0]["lost"]==5
        trace.append(dict(verified=rows))
        print("SAME", rows[0], flush=True)
        return True

    def meter(role, line="fps status"):
        return command(role, line)["details"]

    def measured(stage):
        readings = {r: meter(r) for r in "ab"}
        print("FPS", stage, readings, flush=True)
        trace.append(dict(stage=stage, meters=readings))
        return readings

    def key(name):
        for pressed in (True, False):
            call("b", "input.key", key=name, pressed=pressed)

    game.wait(ready, "new houses", 30)
    assert state("a")["buildings"]==state("b")["buildings"]
    game.wait(lambda: all(meter(r)["server"].get("fps", 0)>0 for r in "ab"), "server meter", 10)
    for sample in measured("startup").values():
        assert sample["enabled"] and sample["client"]["fps"]>0
        assert sample["server"]["moving"] == sample["server"]["parked"] == 0
    key("F1")
    for letter in "FPS":
        key(letter)
    key("ENTER")
    game.wait(lambda: not meter("b")["enabled"], "typed fps")
    key("ESC")
    assert meter("a")["enabled"]
    capture("b","hidden")
    assert meter("b","earth.fps on")["enabled"]
    assert not meter("b","fps off")["enabled"]
    assert meter("b","fps")["enabled"]
    for r in "ab":
        look(r,-1.41,.16)
        capture(r,"row")
    for pressed in (True,False):
        call("a","input.key",key="F3",pressed=pressed)
    game.wait(lambda: command("a","earth.spectator status")["details"]["active"], "free view")
    command("a","earth.spectator move 12 6 3")
    time.sleep(.55)
    capture("a","overview")
    for pressed in (True,False):
        call("a","input.key",key="F3",pressed=pressed)
    game.wait(lambda: not command("a","earth.spectator status")["details"]["active"], "exit free view")
    walk("b",15,10)
    look("b",-1.29,.19)
    walk("a",32,16)
    look("a",0,-.13)
    for pressed in (True,False):
        call("a","input.key",key="F4",pressed=pressed)
    game.wait(lambda: all(state(r)["probe"]==2 for r in "ab"), "probe", 12)
    for r in "ab":
        capture(r,"aim")
    fire(1)
    game.wait(lambda: all(meter(r)["server"].get("moving", 0)>0 for r in "ab"), "moving debris", 7)
    measured("collapse")
    for r in "ab":
        capture(r,"fall")
    game.wait(lambda: same(1), "settled on both peers", 85)
    for r in "ab":
        capture(r,"rubble")
    look("a",0,-.04)
    fire(2)
    assert state("a")["impact"]["target"]=="debris"
    game.wait(lambda: same(2),"second hit on both peers",85)
    assert state("a")["buildings"]==state("b")["buildings"]
    for r in "ab":
        capture(r,"second")
    # Approach the two remaining facades from the clear east side.
    def aim(x,z):
        p = pos("a")
        dx, dz = x-p["x"], z-p["z"]
        look("a",math.atan2(-dx,-dz),math.atan2(.66-p["y"]-1.65,math.hypot(dx,dz)))

    # The south fence has solid posts at x=32 and x=48.
    walk("a",34,16)
    walk("a",34,22)
    walk("a",46,22)
    walk("a",46,18)
    walk("a",48,2)
    aim(32,-4.6)
    capture("a","concrete")
    fire(3,4)
    game.wait(lambda: same(1,4), "concrete settled",85)
    capture("a","concrete-after")
    walk("a",48,-10)
    aim(36,-15.6)
    capture("a","steel")
    fire(4,5)
    try:
        call("a","input.pointer_button",x=472,y=265,button="wheel_up",pressed=True)
    finally:
        call("a","input.pointer_button",x=472,y=265,button="wheel_up",pressed=False)
    game.wait(lambda: state("a")["probe"]==3, "high energy", 10)
    for no, offset in enumerate((2.56,-2.56,1.4,-1.4,.5,-.5,2,-2),5):
        if state("a")["buildings"][5]["lost"]==5:
            break
        aim(36+offset,-15.6)
        fire(no,5,67600)
        game.wait(lambda: state("a")["buildings"][5]["hits"]==no-3,"steel impact",20)
    game.wait(lambda: same(state("a")["buildings"][5]["hits"],5), "steel settled",85)
    count = sum(row["packed"] for row in state("a")["buildings"][3:])
    game.wait(lambda: all(meter(r)["server"].get("parked") == count for r in "ab"), "packed debris", 8)
    for sample in measured("settled").values():
        assert sample["server"]["moving"] == 0 and sample["server"]["active_bodies"] >= 0
    capture("a","steel-after")
    for r in "ab":
        capture(r,"all-after")
    assert state("a")["buildings"] == state("b")["buildings"]
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
        assert "ERROR:" not in log.read_text(encoding="utf8",errors="replace"), log
    print("EARTH_TOWER_PAIR PASS",flush=True)
