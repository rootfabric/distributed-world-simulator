"""Two real clients at a remote point, a prepared mine or the region boundary."""
import math
import os
from pathlib import Path
import struct
import time


def prepare(game):
    if game.station == "far":
        os.environ["DWS_EARTH_TEST_START"] = "12000000,0,1000"
    elif game.station == "slope":
        os.environ["DWS_EARTH_TEST_START"] = "500,0,0"
    elif game.station == "boundary":
        os.environ["DWS_EARTH_TEST_START"] = "-5,0,19.75"
    elif game.station == "return":
        # A new server process reopens the last completed surface trial.
        src = Path(os.environ["DWS_EARTH_RESTORE_TRIAL"]).resolve()
        import shutil
        shutil.copytree(game.terrain_folder(src), game.terrain_folder())
    elif game.station == "deep":
        # Existing 1 km vertical shaft and a crosscut with room for two.
        os.environ["DWS_EARTH_TEST_START"] = "-5,-1000,0"
        root = game.terrain_folder()
        root.mkdir()
        def add(x,y,z):
            xyz = (x,y,z)
            key = "_".join(str(c//16000) for c in xyz)
            with (root/(key+".v1")).open("ab") as f:
                f.write(struct.pack("<HHH", *(c%16000 for c in xyz)))
        for y in range(420,-999000,-580):
            add(-4999,y,0)
        # M4 starts the crate, lamp and shovel at z=-1.8 m. Cut an alcove
        # around their full bodies and a clear approach from the crosscut.
        for x in range(-6500, -3499, 500):
            for z in (-900, -1800, -2300):
                add(x, -999050, z)
                add(x, -998500, z)
        for x in range(-4999,-2198,400):
            for y in (-999000,-998500):
                add(x,y,0)


def exercise(game, call, command, status, capture, walk, look, pos, act, trace):
    if game.station == "surface":
        from earth_surface_trial import exercise_surface
        return exercise_surface(game, command, call, capture, trace)

    def soil(r):
        return command(r,"earth.dig")["details"]

    def check(label,revision):
        game.wait(lambda: all(soil(r)["revision"] == revision for r in "ab"),label,12)
        rows = {r:soil(r) for r in "ab"}
        assert rows["a"]["geometry"] == rows["b"]["geometry"]
        assert rows["a"]["geometry"] and rows["a"]["last"] == rows["b"]["last"]
        for r in "ab":
            capture(r,label)
        entry = dict(terrain=label,copies=rows,players={r:pos(r) for r in "ab"},
                     regions={r:status(r)["region_id"] for r in "ab"})
        trace.append(entry)
        print(entry,flush=True)

    def strike(r,pitch=-1.41):
        prev = soil(r)["revision"]
        look(r,0,pitch)
        for pressed in (True,False):
            call(r,"input.pointer_button",x=472,y=265,button="left",pressed=pressed)
        time.sleep(1.3)
        print("strike",r,prev,soil(r),pos(r),flush=True)
        game.wait(lambda: soil(r)["revision"] == prev+1,"cut",10)
        game.wait(lambda: abs(soil("b" if r=="a" else "a")["peers"][r]-pos(r)["y"])<.06,"remote feet")
        check(game.station+"-"+str(prev+1),prev+1)
        assert set(soil(r)["last"]["removed"]) <= {"matter/soil","matter/basalt"}

    print("station",game.station,pos("a"),pos("b"),soil("a"),flush=True)
    if game.station=="return":
        walk("b",-1.8,6)
        look("b",math.pi/2,-.56)
        check("restored",23)
        import json
        prior=json.loads((Path(os.environ["DWS_EARTH_RESTORE_TRIAL"])/"trial.json").read_text())
        assert soil("a")["geometry"]==prior["trace"][-1]["server_meshes"][-1]
        return
    if game.station=="far":
        assert abs(pos("a")["x"]-12000000)<.1
    if game.station=="deep":
        assert abs(pos("a")["y"]+1000)<.02

        def tools_supported():
            heights = {}
            for r in "ab":
                items = command(r, "character.grip")["details"]["items"]
                heights[r] = {}
                for key in ("crate", "lamp", "shovel"):
                    row = items.get(f"item/grip/{key}/1")
                    if not row or row["ground"] <= 0 or abs(row["height_m"] + 1000) >= 1:
                        return False
                    heights[r][key] = row["height_m"]
            trace.append(dict(mine_tools=heights))
            return True

        game.wait(tools_supported, "tools on the mine floor on both clients")
    act("a","pickup shovel","a")
    look("b",math.pi/2,-.58)
    capture("b","before")
    initial=pos("a")["y"]
    strike("a")
    strike("a")
    assert 1.10 < initial-pos("a")["y"] < 1.20
    if game.station=="slope":
        call("a","movement.set",jump=True,move_z=-.63,look_yaw=0,look_pitch=-.15,ttl_ms=3200)
        time.sleep(4.3)
        exit_pos=pos("a")
        print("left slope",exit_pos,flush=True)
        assert exit_pos["z"] > 7 and abs(exit_pos["y"]) < .01
        trace.append(dict(left_slope=exit_pos))
    if game.station=="deep":
        before=pos("a")
        strike("a",-.25)
        assert abs(pos("a")["y"]-before["y"])<.08
    cuts = [e for e in game.earth.events if e["event"]=="earth_cut"]
    if game.station=="boundary":
        for i in (0,1):
            assert {e["role"] for e in cuts if e["base"]==i and e["removed"]} == {"A","B"}
    messages = (game.folder/"server"/"runtime.log").read_text(encoding="utf-8",errors="replace")
    hashes = [line.split(" mesh=")[1].strip() for line in messages.splitlines() if line.startswith("[earth_dig]")]
    assert hashes == [r["copies"]["a"]["geometry"] for r in trace if "terrain" in r]
    trace.append(dict(server_meshes=hashes))
    for log in list(game.folder.glob("*/runtime.log"))+list((game.folder/"spatial").glob("*.log")):
        assert "ERROR:" not in log.read_text(encoding="utf-8",errors="replace"),log
