"""Earth two-region harvesting check. Only a log is seeded before startup."""
import json
import math
import os
from pathlib import Path
import subprocess
import time

from earth_mvp import GODOT, ROOT, Session, preflight
from live2.live2_automation_client import request


def run(game, report):
    def call(role, method, **params):
        reply = request(game.ports[role], game.token, method, params, 45)
        if not reply.get("ok"):
            raise RuntimeError((role, method, reply.get("error_code")))
        return reply["result"]

    def cmd(role, line):
        out = call(role, "command.execute", line=line)["result"]
        assert out["success"], (role, line, out)
        return out.get("details", out)

    def state(role):
        return call(role, "state.get", kind="automation")["automation"]

    def pack(role="a"):
        return cmd(role, "inventory.pack status")

    def look(yaw, pitch, role="a"):
        call(role, "movement.set", look_yaw=yaw, look_pitch=pitch, ttl_ms=5500)
        time.sleep(.6)

    def snap(name, role="a"):
        call(role, "screenshot.capture", filename=name + ".png")

    def note(label):
        print(label, flush=True)
        report["steps"].append(dict(stage=label, packs={r: pack(r) for r in "ab"}))

    def select(slot):
        cmd("a", f"inventory.hotbar.select {slot}")
        game.wait(lambda: pack()["selected"] == slot, f"selected {slot}")

    def walk(role, x, z):
        for _ in range(15):
            p = state(role)["local_player"]["position"]
            dx, dz = x-p["x"], z-p["z"]
            dist = math.hypot(dx, dz)
            print("walk", role, x, z, p, flush=True)
            if dist < .16:
                return
            dt = max(.33, min(dist / 7, 1.2))
            denom = max(12*dt, dist)
            call(role, "movement.set", move_x=dx/denom, move_z=-dz/denom,
                 sprint=True, ttl_ms=round(1000*dt), look_yaw=0, look_pitch=0)
            time.sleep(dt+.55)
        raise AssertionError((role, x, z, p))

    def pickup_grip(ident):
        row = cmd("a", "character.grip")["items"][ident]
        p = state("a")["local_player"]["position"]
        x, y, z = [v / 1000 for v in row["mm"]]
        yaw = math.atan2(p["x"]-x, p["z"]-z)
        pitch = math.atan2(y-p["y"]-1.55, math.hypot(p["x"]-x, p["z"]-z))
        print("pickup", ident, p, row["mm"], yaw, pitch, flush=True)
        look(yaw, pitch)
        sent = cmd("a", "character.grip pickup " + ident)

        def claimed():
            info = cmd("a", "character.grip")
            last = info["last"]
            if last.get("operation_id") == sent.get("operation_id") and last.get("status") == "REJECTED":
                raise AssertionError((ident, last, p, info["items"][ident]))
            return info["items"][ident]["owner"] == "a"
        game.wait(claimed, "picked up " + ident)

    for role in "ab":
        game.start(role)
        game.wait(lambda: state(role)["local_player"].get("connected"), role+" joined", 160)
    game.wait(lambda: all((game.folder / r / "range-ready").exists() for r in "ab"), "both ready", 100)
    print("players", [state(r)["local_player"]["position"] for r in "ab"], flush=True)
    time.sleep(2)
    note("spawn")
    if os.getenv("DWS_INV_TIMING") == "1":
        look(0, -.46)
        cmd("a", "player.interact")
        game.wait(lambda: pack()["chest"].endswith("/4"), "industrial chest opened")
        ident = pack()["player"][0]
        for _ in range(12):
            for src, dst in [("player 1", "external 1"), ("external 1", "external 48"),
                             ("external 48", "player 1")]:
                area, number = dst.split()
                cmd("a", f"inventory.pack move {src} {dst}")
                game.wait(lambda: (view := pack())[area][int(number)-1] == ident and not view["pending"], dst, 10)
        game.wait(lambda: state("a")["item_graph_checksum"] == state("b")["item_graph_checksum"] != "", "same graph")
        snap("wide-industrial")
        note("industrial transfers")
        cmd("a", "inventory.toggle")
        game.wait(lambda: not (view := pack())["chest"] and not view["pending"], "closed industrial")
        look(math.atan2(1.35, 2.6), -.42)
        cmd("a", "player.interact")
        game.wait(lambda: pack()["chest"].endswith("/3"), "regular chest opened")
        cmd("a", "inventory.pack move player 1 external 24")
        game.wait(lambda: (view := pack())["external"][23] == ident and not view["pending"], "same item in regular chest")
        game.wait(lambda: state("a")["item_graph_checksum"] == state("b")["item_graph_checksum"] != "", "same graph")
        note("regular chest")
        snap("wide-regular")
        if os.getenv("DWS_INV_OUTSIDE") == "1":
            def pointer(x, y, pressed=None):
                pos = dict(x=x*944/1600, y=y*944/1600+(600-944*900/1600)/2)
                if pressed is None:
                    call("a", "input.pointer_move", **pos)
                else:
                    call("a", "input.pointer_button", **pos, button="left", pressed=pressed)
            for area, index, x, y in [("external", 23, 1442, 345), ("player", 2, 322, 187)]:
                before = pack()
                dropped = before[area][index]
                assert dropped and not before["pending"], (area, index, before)
                previous = before["last"].get("operation_id")
                pointer(x,y)
                pointer(x,y,True)
                pointer(30,400)
                pointer(30,400,False)
                game.wait(lambda: not (view := pack())[area][index] and not view["pending"]
                          and view["last"].get("operation_id") != previous
                          and view["last"]["status"] == "SUCCEEDED", "drop from " + area, 10)
                assert dropped not in pack()["quantities"]
                game.wait(lambda: state("a")["item_graph_checksum"] == state("b")["item_graph_checksum"] != "", "drop replicated")
            snap("wide-dropped")
            note("outside drops")
        print("INV_TIMING_PASS", game.head)
        return
    if os.getenv("DWS_INV_CURSOR") == "1":
        cmd("a", "inventory.toggle")
        game.wait(lambda: pack()["visible"], "bag visible")
        def click(index, button):
            x = (268 + index % 8 * 100) * 944 / 1600
            y = (230 + index // 8 * 100) * 944 / 1600 + (600 - 944 * 900 / 1600) / 2
            call("a", "input.pointer_move", x=x, y=y)
            for down in (True, False):
                call("a", "input.pointer_button", x=x, y=y, button=button, pressed=down)
        def counts(src):
            view = pack()
            return [view["quantities"].get(view["player"][i],0) for i in (src, 5, 6)]
        for src in (0,1):
            assert counts(src) == [3,0,0]
            click(src, "right")
            time.sleep(.4)
            snap("half-" + str(src))
            print("held", pack()["carried"], flush=True)
            game.wait(lambda: pack()["carried"] == 2, "RMB holds two", 5)
            click(5, "right")
            game.wait(lambda: counts(src) == [2,1,0] and pack()["carried"] == 1, "one placed", 10)
            click(6, "left")
            game.wait(lambda: counts(src) == [1,1,1] and not pack()["carried"], "remaining placed", 10)
            snap("split-" + str(src))
            for j in (5,6):
                click(j, "left")
                click(src, "left")
                game.wait(lambda: not pack()["player"][j], "restacked", 10)
            assert counts(src) == [3,0,0]
        note("cursor")
        game.wait(lambda: state("a")["item_graph_checksum"] == state("b")["item_graph_checksum"] != "", "same graph")
        print("INV_CURSOR_PASS",game.head,flush=True)
        return
    if os.getenv("DWS_INV_TIMBER_A") == "1":
        select(2)
        walk("a", -31, 26)
        game.wait(lambda: state("a")["seam_crossings"] == 1, "player a owns region A inventory")
        walk("a", -33.25, 26)
        look(0, -.67)
        snap("timber-A")
        for pressed in (True, False):
            call("a", "input.key", key="E", pressed=pressed)
        time.sleep(1)
        print("timber A", cmd("a","earth.houses").get("swing"), flush=True)
        def credited():
            rows = [pack(r)["harvest"] for r in "ab"]
            return (rows[0] == rows[1] and len(rows[0]) == 1 and rows[0][0]["quantity"] == 40000
                    and rows[0][0]["definition_id"] == "item/harvest/wood/oak"
                    and rows[0][0]["location"].get("player_id") == "a")
        game.wait(credited, "both see exactly 40 L oak on A", 20)
        note("gather-A")
        walk("a", -33.25, 16)
        game.wait(lambda: state("a")["seam_crossings"] == 2 and credited(), "back on B with same wood")
        note("return-B")
        assert report["steps"][-1]["packs"]["a"]["harvest"] == report["steps"][-2]["packs"]["a"]["harvest"]
        game.wait(lambda: state("a")["item_graph_checksum"] == state("b")["item_graph_checksum"] != "", "same graph")
        print("TIMBER_A_PASS", game.head, flush=True)
        return
    look(0, -.67)
    select(5)
    lamp = "item/grip/lamp/1"
    pickup_grip(lamp)
    def ready():
        body = cmd("a", "character.pose")["engine"]["body"]
        return body.get("grip") == "lamp" and body.get("held")

    game.wait(ready, "lamp visible in hand")
    lamp_errors = []
    for i, lit in enumerate((True, False, True, False)):
        start = time.perf_counter()
        cmd("a", "player.flashlight.toggle")
        local = cmd("a", "character.pose")["engine"]["body"]
        while local["light"] != lit and time.perf_counter() - start < 4.0:
            local = cmd("a", "character.pose")["engine"]["body"]
        elapsed = round((time.perf_counter() - start)*1000, 1)
        game.wait(lambda: all(cmd(r, "character.grip")["items"][lamp]["lit"] == lit for r in "ab"),
                  f"both lamp={lit}, local LIVE.2 sample {elapsed} ms")
        sample = cmd("a", "character.pose")["lamp_sample"]
        clients = {r: cmd(r, "character.grip")["items"][lamp]["lit"] for r in "ab"}
        record = dict(lit=lit, local_sample_ms=elapsed, clients=clients, rendered=sample)
        report["lamp"].append(record)
        print("rendered", record, flush=True)
        if (local["light"] != lit or sample.get("enabled") != lit
                or not 1 <= sample.get("frames", -1) <= 2 or set(clients.values()) != {lit}):
            lamp_errors.append(record)
        if i < 2:
            snap("lamp-" + ("on" if lit else "off"))
    crate = "item/grip/crate/1"
    pickup_grip(crate)
    game.wait(lambda: any(c["item_id"] == crate for c in pack()["crates"]), "crate picked up")
    select(1)
    walk("a", -33.25, -10.4)
    look(0, -.67)
    snap("log")
    for pitch in (-.67, -.74, -.82, -.6):
        look(0, pitch)
        for pressed in (True, False):
            call("a", "input.key", key="E", pressed=pressed)
        time.sleep(1)
        house = cmd("a", "earth.houses")
        print("timber", house.get("wood"), house.get("swing"), flush=True)
        if not house["wood"]:
            break
    note("gather")
    walk("a", -33.25, -14.4)
    for pitch in (.48, .44, .40, .37):
        look(0, pitch)
        snap("hill-" + str(round(100*pitch)))
        cmd("a", "hill dig")
        time.sleep(2)
        hill = cmd("a", "hill info")
        print("hill", hill["revision"], hill["last"], hill["accounts"], flush=True)
        if hill["revision"]:
            break
    note("dig")
    cmd("a", "inventory.toggle")
    game.wait(lambda: pack()["visible"], "pack open")
    snap("backpack")
    print("backpack", pack()["batches"], flush=True)
    oak = "item/harvest/wood/oak"
    iron = "item/harvest/mineral/iron-ore"

    def batches(definition, role="a"):
        return [row for row in pack(role)["batches"] if row["definition_id"] == definition]

    def slot(row):
        return f'{row["area"]} {row["slot"]}'

    def total(definition, role="a"):
        return sum(row["quantity"] for row in pack(role)["harvest"] if row["definition_id"] == definition)

    def visible(role, ident):
        return ident in cmd(role, "world.items.status")["v0_p1"]["presentation_item_ids"]

    def settle(label):
        game.wait(lambda: not pack()["pending"], label)
        result = pack()["last"]
        assert result["status"] == "SUCCEEDED", (label, result)

    wood = batches(oak)
    ore = batches(iron)
    assert len(wood) == 1 and wood[0]["quantity"] == 40000 and abs(wood[0]["kg"]-30) < .001, wood
    assert len(ore) == 1 and ore[0]["quantity"] >= 2, ore
    assert abs(ore[0]["kg"] - 4100*ore[0]["quantity"]/64) < .001, ore
    expected = {oak:40000, iron:ore[0]["quantity"]}
    for kind, quantity in ((oak, 500), (iron, 1)):
        cmd("a", f"inventory.pack split {slot(batches(kind)[0])} {quantity}")
        settle("split "+kind)
        game.wait(lambda: len(batches(kind)) == 2, "two stacks")
        left, right = batches(kind)
        assert total(kind) == expected[kind]
        cmd("a", f"inventory.pack stack {slot(right)} {slot(left)}")
        settle("stack "+kind)
        game.wait(lambda: len(batches(kind)) == 1 and total(kind) == expected[kind], "one stack")
    note("split-stack")
    cmd("a", "inventory.toggle")
    game.wait(lambda: not pack()["visible"], "pack closed")
    walk("a", -33.25, -1)
    walk("b", -30.45, -1)
    for kind, quantity in ((oak, 500), (iron, 1)):
        label = kind.rsplit("/", 1)[1]
        look(-math.pi/2, -.75)
        look(math.pi/2, -.75, "b")
        cmd("a", "inventory.toggle")
        game.wait(lambda: pack()["visible"], "pack opened")
        cmd("a", f"inventory.pack drop {slot(batches(kind)[0])} {quantity}")
        settle("drop "+kind)
        cmd("a", "inventory.toggle")

        def world(role):
            return [row for row in pack(role)["harvest"]
                    if row["definition_id"] == kind and row["location"]["kind"] == "WORLD"]
        game.wait(lambda: all(len(world(r)) == 1 for r in "ab"), "world pickup replicated")
        ident = world("b")[0]["item_id"]
        game.wait(lambda: all(visible(r, ident) for r in "ab"), "world model on both clients")
        assert all(world(r)[0]["quantity"] == quantity and total(kind, r) == expected[kind] for r in "ab")
        note("drop-" + label)
        time.sleep(.6)
        snap("drop-"+label, "b")
        cmd("b", "player.interact")
        game.wait(lambda: not world("a") and batches(kind, "b"), "picked up "+kind)
        assert batches(kind, "b")[0]["quantity"] == quantity
        assert all(total(kind, r) == expected[kind] for r in "ab")
        note("pickup-" + label)
    before = pack("b")["batches"]
    for z, count in ((24, 1), (16, 2)):
        walk("b", -30.45, z)
        game.wait(lambda: state("b")["seam_crossings"] == count, "regional crossing " + str(count))
        assert pack("b")["batches"] == before
        note("crossing-"+str(count))

    def carried_crate():
        return next(c for c in pack()["crates"] if c["item_id"] == crate)

    def change_box(action):
        cmd("a", "inventory.pack " + action)
        settle(action)

    def show_bag(opened):
        if pack()["visible"] != opened:
            cmd("a", "inventory.toggle")
            game.wait(lambda: pack()["visible"] == opened, "pack visibility")

    def drop_box(kg):
        change_box("drop " + slot(carried_crate()))
        show_bag(False)
        grams = round(1000*kg)
        game.wait(lambda: all(cmd(r,"character.grip")["items"][crate].get("grams") == grams
                              for r in "ab"), f"both clients see {grams} g")
        report.setdefault("crate_grams", []).append(grams)
        time.sleep(.9)

    look(math.pi, -.75)
    show_bag(True)
    empty = carried_crate()
    dry = empty["kg"]
    initial = pack()["totals"]["kg"]
    source = batches(oak)[0]
    change_box("crate " + slot(empty))
    game.wait(lambda: pack()["chest"].endswith(crate), "crate opened")
    assert len(pack()["external"]) == 12
    change_box(f"move {slot(source)} external 12")
    change_box("split external 12 125")
    change_box("portion external 12 external 1 1")
    game.wait(lambda: any(x["area"] == "external" and x["quantity"] == 126 for x in batches(oak)), "single unit transferred")
    game.wait(lambda: len([x for x in batches(oak) if x["area"] == "external"]) == 2, "split in crate")
    change_box("sort external")
    game.wait(lambda: pack()["external"][0] == source["item_id"], "sorted crate")
    change_box("merge external")
    game.wait(lambda: len([x for x in batches(oak) if x["area"] == "external"]) == 1, "merged crate")
    game.wait(lambda: math.isclose(carried_crate()["cargo_kg"], source["kg"]), "crate loaded")
    assert math.isclose(pack()["totals"]["kg"], initial)
    note("loaded")
    snap("loaded")
    change_box("crate " + slot(empty))
    game.wait(lambda: not pack()["chest"], "crate closed")
    drop_box(dry + source["kg"])
    pickup_grip(crate)
    game.wait(lambda: any(c["item_id"] == crate for c in pack()["crates"]), "loaded crate recovered")
    show_bag(True)
    change_box("crate " + slot(carried_crate()))
    game.wait(lambda: pack()["external"] and pack()["external"][0] == source["item_id"], "load preserved")
    change_box("move external 1 " + slot(source))
    game.wait(lambda: carried_crate()["cargo_kg"] == 0, "crate emptied")
    change_box("crate " + slot(carried_crate()))
    game.wait(lambda: not pack()["chest"], "empty crate closed")
    drop_box(dry)
    note("unloaded")
    walk("a", -32, 1)
    walk("a", 2.45, 1)
    look(0, -.46)
    snap("industrial")
    cmd("a", "player.interact")
    game.wait(lambda: pack()["chest"] == "container/earth/station/4", "industrial chest opened")
    assert len(pack()["external"]) == 48
    change_box(f"move {slot(source)} external 48")
    game.wait(lambda: pack()["external"][47] == source["item_id"], "stored in last slot")
    change_box("split external 48 123")
    change_box("sort external")
    game.wait(lambda: pack()["external"][0] == source["item_id"], "sorted industrial chest")
    snap("industrial-open")
    change_box("merge external")
    change_box("move external 1 " + slot(source))
    game.wait(lambda: all(not x for x in pack()["external"]), "industrial chest emptied")
    assert batches(oak)[0]["quantity"] == source["quantity"]
    note("industrial")
    show_bag(False)
    game.wait(lambda: state("a")["item_graph_checksum"] == state("b")["item_graph_checksum"] != "",
              "same canonical graph")
    for log in game.folder.glob("*/runtime.log"):
        assert "ERROR:" not in log.read_text(encoding="utf-8",errors="replace"), log
    assert not lamp_errors, lamp_errors
    print("EARTH_INV_PHYSICAL_PASS", game.head, flush=True)



if __name__ == "__main__":
    os.environ.update(DWS_EARTH_MVP="1", DWS_DUEL="0", DWS_EARTH_KART="0",
                      DWS_EARTH_SURFACE="drain 20260726", DWS_EARTH_TEST_START="2.45,0,1" if os.getenv("DWS_INV_TIMING") == "1" else "-33.25,0,-4",
                      BREAKPOINT_RUNTIME_DISABLED="1", DWS_INV_LAMP_PROBE="1")
    preflight(GODOT)
    session = Session(GODOT, test=True, regional=True)
    report = dict(head=session.head, passed=False, lamp=[], steps=[])
    try:
        subprocess.run([str(Path(GODOT).with_suffix(".console.exe")), "--headless", "--path", str(ROOT),
                        "--script", "res://tools/earth_inv_physical_fixture.gd", "--", session.slot],
                       check=True, timeout=60)
        session.boot()
        run(session, report)
        session.check()
        report["passed"] = True
    except Exception as exc:
        report["error"] = repr(exc)
        raise
    finally:
        (session.folder / "harvest.json").write_text(json.dumps(report, indent=2))
        session.close()
