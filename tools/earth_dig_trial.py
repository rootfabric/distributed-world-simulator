"""Two rendered clients. Change terrain through a held shovel and LIVE2 mouse input."""
import math
import time


def exercise(game, call, command, status, capture, toggle, walk, look, pos, act, trace):
    def soil(r):
        return command(r, "earth.dig")["details"]

    def click(r):
        for pressed in (True, False):
            call(r, "input.pointer_button", x=472, y=265, button="left", pressed=pressed)
        time.sleep(.85)

    def checkpoint(stage, rev):
        rows = {r:soil(r) for r in "ab"}
        print(stage,rows,flush=True)
        for key in ("revision","geometry","cuts","tiles","last"):
            assert rows["a"][key] == rows["b"][key], (key,rows)
        assert rows["a"]["revision"] == rev
        if rev:
            assert rows["a"]["tiles"] > 0 and rows["a"]["cuts"] > 0
            assert len(rows["a"]["geometry"]) == 64
        for r in "ab":
            capture(r,stage)
        trace.append(dict(terrain=stage, copies=rows, players={r:pos(r) for r in "ab"}))

    def dig(r, rev):
        other = "b" if r=="a" else "a"
        look(r,0,-1.41)
        click(r)
        print("scoop",rev, soil(r),pos(r),soil(other),flush=True)
        game.wait(lambda: all(soil(p)["revision"] == rev for p in "ab"),"terrain replicated",8)
        depth = soil(r)["last"]["depth_m"]
        assert depth > .45
        game.wait(lambda: abs(pos(r)["y"] + depth) < .06 and
                  abs(soil(other)["peers"][r] + depth) < .09 and
                  abs(soil(r)["local_y"] + depth) < .09, "both bodies on new floor",8)
        checkpoint("dig-"+str(rev),rev)

    def climb(r):
        call(r,"movement.set",jump=True,move_z=-.63,look_yaw=0,look_pitch=-.18,ttl_ms=3600 if r == "b" else 1300)
        time.sleep(4.8 if r == "b" else 2.6)
        print("climb", r,pos(r),flush=True)
        assert abs(pos(r)["y"]) < .01

    act("a","pickup shovel","a")
    walk("a",-5,6)
    walk("b",-1.8,6)
    look("b",math.pi/2,-.56)
    look("a",0,-1.41)
    checkpoint("before",0)
    toggle("a")
    time.sleep(.4)
    click("a")
    toggle("a")
    time.sleep(.4)
    assert soil("a")["revision"] == 0
    dig("a",1)
    dig("a",2)
    dig("a",3)
    climb("a")
    look("a",0,-.44)
    checkpoint("empty",3)
    walk("a",-5,11)
    walk("b",-3,11)
    look("a",-math.pi/2,-.15)
    look("b",math.pi/2,-.15)
    act("a","give","b")
    walk("b",-3,24)
    walk("a",-6,24)
    look("a",-math.pi/2,-.55)
    game.wait(lambda: all(status(r)["region_id"]=="region/user1/b" for r in "ab"), "both exterior")
    for rev in range(4,24):
        dig("b",rev)
    assert 11 < soil("b")["last"]["depth_m"] < 12
    checkpoint("shaft",23)
    climb("b")
    walk("b",0,28)
    walk("b",0,11)
    walk("a",-6,11)
    game.wait(lambda: all(status(r)["region_id"]=="region/user1/a" for r in "ab"),"both back")
    look("a",-.20,-.42)
    look("b",.8,-.32)
    checkpoint("return",23)
    server = (game.folder/"server"/"runtime.log").read_text(encoding="utf-8", errors="replace")
    meshes = [line.split(" mesh=")[1].strip() for line in server.splitlines() if line.startswith("[earth_dig]")]
    assert len(meshes) == 23 and len(set(meshes)) == 23
    for row in trace:
        if row.get("terrain","").startswith("dig-"):
            data = row["copies"]["a"]
            assert data["geometry"] == meshes[data["revision"] - 1]
    cuts = [e for e in game.earth.events if e["event"] == "earth_cut"]
    assert [e["role"] for e in cuts] == ["B"]*3 + ["A"]*20
    trace.append(dict(server_meshes=meshes))
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
        assert "ERROR:" not in log.read_text(encoding="utf-8", errors="replace"), log
