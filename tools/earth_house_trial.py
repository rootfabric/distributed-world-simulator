"""Earth MVP house checks. Only mouse/keyboard and gameplay inputs over LIVE2."""
import time


def exercise(game, call, command, status, capture, toggle, walk, look, pos, act, trace):
    def report(role):
        return command(role, "earth.houses")["details"]

    def click(role):
        for pressed in (True, False):
            call(role, "input.pointer_button", x=472, y=265, button="left", pressed=pressed)
        time.sleep(.35)

    def same(index, count):
        a, b = [report(r)["buildings"][index] for r in "ab"]
        if a["hits"] < count or a["phase"] or a != b:
            return False
        assert a["removed"] > 0 and a["lost"] > 0 and a["packed"] > 0, a
        trace.append(dict(settled=index, copies=[a,b]))
        print("settled",a,flush=True)
        return True

    def overview(name):
        toggle("a")
        time.sleep(.35)
        command("a", "earth.spectator move 10 7 -21")
        time.sleep(.55)
        capture("a",name)

    def strike(role, index, name):
        before = report(role)
        print("strike",role,pos(role),before["pitch"],flush=True)
        count = before["buildings"][index]["hits"]+1
        capture(role, name+"-ready")
        click(role)
        print(report(role),flush=True)
        game.wait(lambda: report(role)["buildings"][index]["hits"] == count, name+" hit", 6)
        for r in "ab":
            capture(r, name+"-fall")
        game.wait(lambda: same(index,count),name+" settled",35)
        for r in "ab":
            capture(r, name+"-after")

    act("a","pickup shovel","a")
    look("a",0,0)
    click("a")
    assert not report("a")["swing"]
    def missed():
        details = command("a", "earth.dig")["details"]
        return details["revision"] == 0 and bool(details["feedback"])
    game.wait(missed, "horizontal shovel miss reaches both ends", 5)
    act("a","drop","")
    # After dropping the shovel the active hotbar slot is empty.
    try:
        call("a", "input.key", key="9", pressed=True)
    finally:
        call("a", "input.key", key="9", pressed=False)
    look("a",0,-.04)
    look("b",0,.08)
    for r in "ab":
        capture(r,"street")
    print("first",report("a"),flush=True)
    click("a")
    game.wait(lambda: report("a")["swing"].get("site")==-1,"out of reach")
    call("a","movement.set",move_z=1,look_yaw=0,sprint=True,ttl_ms=1300)
    time.sleep(2.0)
    stop = pos("a")
    assert -7.7 < stop["z"] < -7.50, stop
    trace.append(dict(blocked=stop))
    walk("a",-5,-6.1)
    look("a",0,-.2)
    look("b",.95,-.08)
    toggle("a")
    time.sleep(.4)
    click("a")
    assert report("a")["buildings"][0]["hits"]==0
    toggle("a")
    time.sleep(.5)
    look("a",0,-.2)
    overview("skyline")
    toggle("a")
    time.sleep(.4)
    look("a",0,-.2)
    strike("a",0,"brick")
    walk("b",5,-7.15)
    look("b",0,-.2)
    look("a",-1.35,-.06)
    strike("b",1,"concrete")
    walk("b",5,-4)
    walk("b",16.4,-4)
    walk("b",16.4,-13.1)
    look("b",0,-.2)
    look("a",0,-.04)
    overview("tower-before")
    strike("b",2,"tower")
    walk("b",19.6,-13.1)
    look("b",0,-.2)
    strike("b",2,"second")
    toggle("a")
    time.sleep(.35)
    walk("a",-5,24)
    game.wait(lambda: status("a")["region_id"]=="region/user1/b", "outside after collapse")
    walk("a",-5,16)
    game.wait(lambda: status("a")["region_id"]=="region/user1/a", "back after collapse")
    assert report("a")["buildings"] == report("b")["buildings"]
    trace.append(dict(returned=status("a")["seam_crossings"],buildings=report("a")["buildings"]))
    for r in "ab":
        state = status(r)
        assert state["local_player"]["connected"]
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
        txt = log.read_text(encoding="utf-8",errors="replace")
        assert "ERROR:" not in txt, log
