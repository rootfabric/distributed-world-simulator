"""Exercise the same workshop commands a user can issue in the Earth console."""
import json
import os
import sys
import time

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def run(game, mounts=False, materials=False, grid=False, modules=False):
    def call(role, method, **params):
        reply = request(game.ports[role], game.token, method, params, 15)
        assert reply.get("ok"), reply.get("error_code")
        return reply["result"]

    def cmd(role, action="status"):
        result = call(role, "command.execute", line="workshop "+action)["result"]
        assert result["success"], (role, action, result)
        return result.get("details", {})

    def action(role, line, change=1, denied=False):
        before = cmd(role)
        cmd(role, line)
        game.wait(lambda: not cmd(role)["pending"], line+" ack")
        after = cmd(role)
        assert bool(after["reason"]) == denied, (line, after["reason"])
        version = before["rev"] + change
        assert after["rev"] == version
        other = "b" if role == "a" else "a"
        game.wait(lambda: cmd(other)["rev"] == version, "both rev "+str(version))
        assert cmd(other)["rows"] == after["rows"]
        steps.append([role, line, version, after["reason"]])
        return after

    for role in "ab":
        game.start(role)
        game.wait(lambda: call(role, "state.get", kind="automation")["automation"]
                  ["local_player"].get("connected"), role+" joined", 160)
    steps = []
    initial = cmd("a")
    assert initial["rows"] == cmd("b")["rows"] and len(initial["rows"]) >= 25
    if grid or modules:
        # Same spawn as PLAY_WORKSHOP.cmd. Do not step towards the room or
        # substitute a command with a known id for the actual keyboard event.
        def key(name, **mods):
            for pressed in (True, False):
                call("a", "input.key", key=name, pressed=pressed, **mods)
            time.sleep(.45)

    if modules:
        call("a", "movement.set", look_yaw=0, look_pitch=.035, ttl_ms=8000)
        time.sleep(1)
        print("tower target", cmd("a")["target"], flush=True)
        game.wait(lambda: cmd("a")["target"] == -3, "tower")
        key("C", ctrl=True)
        draft = cmd("a")["draft"]
        assert draft["source"] == -3 and len(draft["pieces"]) == 699
        cmd("a", "editor pick 1")
        cmd("a", "editor color scarlet")
        cmd("a", "editor material steel")
        time.sleep(1)
        call("a", "screenshot.capture", filename="module.png")
        placed = action("a", "editor replace")
        tower = placed["rows"][0]
        assert len(tower["pieces"]) == 699 and tower["pieces"][0][7:11:3] == ["scarlet", "steel"]
        assert placed["retired"] == [-3] and len(cmd("b")["buildings"]) == 5
        game.wait(lambda: cmd("a")["target"] == tower["id"], "replacement target")
        call("b", "movement.set", look_yaw=.25, look_pitch=.61, ttl_ms=5000)
        time.sleep(1)
        call("b", "screenshot.capture", filename="replacement.png")
        restored = action("a", "undo")
        assert restored["rows"] == initial["rows"] and restored["retired"] == []
        duplicate = action("a", "put copy 2050 0 -590 0 0")
        assert duplicate["rows"][-1]["pieces"] == tower["pieces"]
        assert len(cmd("b")["buildings"]) == 6
        assert action("a", "undo")["rows"] == initial["rows"]
        game.check()
        (game.folder / "modules.json").write_text(json.dumps(
            dict(head=game.head, source=draft["source"], pieces=len(tower["pieces"]),
                 replacement=tower["id"], duplicate=duplicate["rows"][-1]["id"],
                 steps=steps), ensure_ascii=False, indent=2), encoding="utf-8")
        print("MODULES_PASS", game.head, game.folder, flush=True)
        return
    if grid:
        call("a", "movement.set", look_yaw=-.48, look_pitch=-.23, ttl_ms=8000)
        time.sleep(1)
        aimed = cmd("a")
        print("facade target", aimed["target"], aimed["preview"], flush=True)
        assert aimed["target"] > 0
        key("C", ctrl=True)
        after = cmd("a")
        call("a", "screenshot.capture", filename="grid.png")
        print("Ctrl+C", after["editor"], len(after.get("draft", {}).get("pieces", [])), flush=True)
        assert after["editor"] and len(after["draft"]["pieces"]) == 104
        assert after["rows"] == initial["rows"] and after["rev"] == initial["rev"]
        key("ESC")
        key("C", shift=True)
        node = cmd("a")
        assert node["editor"] and 0 < len(node["draft"]["pieces"]) < 104
        key("ESC")
        key("B")
        key("C", ctrl=True)
        again = cmd("a")
        assert again["editor"] and len(again["draft"]["pieces"]) == 104
        saved = action("a", "editor save", 0)
        assert len(saved["book"][0]["pieces"]) == 104 and cmd("b")["rows"] == initial["rows"]
        game.check()
        (game.folder / "grid.json").write_text(json.dumps(
            dict(head=game.head, target=aimed["target"], pieces=len(after["draft"]["pieces"]),
                 node=len(node["draft"]["pieces"]), from_walk=len(again["draft"]["pieces"]),
                 saved=len(saved["book"][0]["pieces"]), steps=steps), indent=2), encoding="utf-8")
        print("GRID_PASS", game.head, game.folder, flush=True)
        return
    if materials:
        pillar = action("a", "put pillar 1200 0 100 0 0")["rows"][-1]["id"]
        cube = action("a", "put cube 1235 0 100 0 0")["rows"][-1]["id"]
        cmd("a", f"editor capture {pillar}")
        assert len(cmd("a")["draft"]["pieces"]) == 2
        cmd("a", "editor pick 1")
        cmd("a", "editor color scarlet")
        cmd("a", "editor material sheet")
        time.sleep(.8)
        call("a", "screenshot.capture", filename="materials.png")
        plan = action("a", "editor save", 0)["book"][0]["pieces"]
        assert plan[0][7] == "scarlet" and plan[0][10] == "sheet"
        action("a", f"remove {pillar}")
        action("a", f"remove {cube}")
        cmd("a", "grid 1")
        for axis in "xzy":
            cmd("a", f"rotate {axis} 90")
        call("a", "movement.set", look_yaw=0, look_pitch=-.61, ttl_ms=6000)
        game.wait(lambda: not cmd("a")["blocked"] and cmd("a")["preview"][1]=="copy", "3-axis preview")
        preview = cmd("a")["preview"]
        assert not preview[5].isdigit()
        rotated = action("a", "place")["rows"][-1]
        assert rotated["t"] >= 4
        action("a", "undo")
        cmd("a", "rotate reset")
        row = action("a", "put copy 1225 0 100 0 0")["rows"][-1]
        cmd("a", "layout inspect")
        cmd("b", "layout inspect")
        call("a", "movement.set", look_yaw=0, look_pitch=0, ttl_ms=8000)
        call("b", "movement.set", look_yaw=.88, look_pitch=-.14, ttl_ms=8000)
        time.sleep(.85)
        call("b", "screenshot.capture", filename="intact.png")
        impacts = []
        for i in range(3):
            before = cmd("a")["rev"]
            for pressed in (True,False):
                call("a","input.pointer_button", x=472, y=265, button="left", pressed=pressed)
            game.wait(lambda: cmd("a")["rev"]==before+1 and cmd("b")["rev"]==before+1, "strike "+str(i+1), 7)
            a, b = cmd("a"), cmd("b")
            assert a["rows"]==b["rows"] and a["book"][0]["pieces"]==plan
            damage = a["rows"][-1]["damage"]["0"]
            print("impact", damage, flush=True)
            assert damage["material"]=="sheet" and a["rows"][-1]["id"]==row["id"]
            impacts.append(damage)
            time.sleep(.7)
            call("b", "screenshot.capture", filename=f"hit-{i+1}.png")
        assert impacts[0]["depth"] and impacts[-1]["stage"]=="broken"
        action("b", f"remove {row['id']}")
        assert initial["rows"]==cmd("a")["rows"]
        # Move close enough that even the far corners fit in the 8 m reach.
        call("a", "movement.set", move_z=1, look_yaw=0, look_pitch=0, ttl_ms=380)
        time.sleep(1.0)
        cmd("a","layout single")
        time.sleep(.4)
        cmd("a","editor capture 1")
        full = cmd("a")["draft"]["pieces"]
        assert len(full)==104
        time.sleep(.6)
        call("a","screenshot.capture",filename="room-editor.png")
        saved = action("a","editor save",0)["book"][0]
        assert saved["pieces"]==full
        clone = action("a","put copy 1200 0 553 0 0")["rows"][-1]
        assert clone["pieces"]==full
        action("a","undo")
        assert initial["rows"]==cmd("b")["rows"]
        game.check()
        (game.folder / "materials.json").write_text(json.dumps(
            dict(head=game.head, steps=steps, plan=plan, preview=preview, impacts=impacts, cloned_parts=len(full)),
            ensure_ascii=False, indent=2), encoding="utf-8")
        print("MATERIALS_PASS", game.head, game.folder, flush=True)
        return
    if mounts:
        def buildings_ready():
            sites = cmd("a")["buildings"]
            return len(sites) == 6 and all(s["surfaces"] for s in sites) and sites == cmd("b")["buildings"]

        game.wait(buildings_ready, "six replicated buildings")
        cmd("a", "editor open")
        cmd("a", "editor digits")
        action("a", "editor save", 0)
        call("a", "movement.set", look_yaw=0, look_pitch=.035, ttl_ms=8000)
        time.sleep(1)
        aimed = cmd("a")
        print("mount preview", aimed["preview"], aimed["blocked"], aimed["target"], flush=True)
        assert aimed["target"] == -2 and not aimed["blocked"] and aimed["preview"][-1] == "-2"
        call("a", "screenshot.capture", filename="mount-preview.png")
        sign = action("a", "place")["rows"][-1]
        assert sign["parent"] == -2 and sign["z"] == -894 and len(sign["pieces"]) == 11
        cmd("a", "layout inspect")
        cmd("b", "layout inspect")
        call("b", "movement.set", look_yaw=.64, look_pitch=.025, ttl_ms=6000)
        time.sleep(.8)
        call("a", "screenshot.capture", filename="mount.png")
        call("b", "screenshot.capture", filename="observer.png")
        cmd("a", "layout single")
        cmd("a", "select switch")
        game.wait(lambda: cmd("a")["target"] == sign["id"] and not cmd("a")["blocked"], "sign is a new support")
        child = action("a", "place")["rows"][-1]
        assert child["parent"] == sign["id"]
        action("b", f"remove {sign['id']}", 0, True)
        held = action("a", f"take {sign['id']}")["held"]
        assert len(held) == 2
        game.wait(lambda: cmd("a")["target"] == -2 and not cmd("a")["blocked"], "remount on concrete")
        restored = action("a", "place")
        assert restored["rows"][-2:] == [sign, child]
        action("b", f"remove {child['id']}")
        action("b", f"remove {sign['id']}")
        assert cmd("a")["rows"] == initial["rows"]
        game.check()
        (game.folder / "mounts.json").write_text(json.dumps(
            dict(head=game.head, steps=steps, sites=aimed["buildings"], preview=aimed["preview"],
                 sign=sign, child=child), ensure_ascii=False, indent=2), encoding="utf-8")
        print("MOUNTS_PASS", game.head, game.folder, flush=True)
        return
    call("a", "movement.set", look_yaw=0, look_pitch=-.18, ttl_ms=4000)
    time.sleep(1)
    call("a", "screenshot.capture", filename="workshop.png")
    # Keep the entire 1 m plate clear of the half wall in front of the room.
    call("a", "movement.set", look_yaw=-.75, look_pitch=-.70, ttl_ms=6000)
    time.sleep(.7)
    cmd("a", "select plate")
    selection = cmd("a")
    print("preview", selection["preview"], selection["blocked"], flush=True)
    game.wait(lambda: not cmd("a")["blocked"], "green ghost")
    time.sleep(.5)
    call("a", "screenshot.capture", filename="preview.png")
    placed = action("a", "place")
    assert placed["rows"][-1]["k"] == "plate"
    action("a", "undo")
    desk = action("a", "put table 1200 0 0 0 0")["serial"]
    action("b", "put cube 1272 0 32 0 0", 0, True)  # right front leg
    action("b", "put cube 1200 0 0 0 0")  # free space below tabletop
    action("b", "undo")
    action("a", "put cube 1200 0 300 0 0", 0, True)
    action("b", f"put light 1200 90 0 0 {desk}", 0, True)
    lit = action("a", f"put light 1200 90 0 0 {desk}")
    call("a", "movement.set", look_yaw=0, look_pitch=-.12, ttl_ms=4000)
    time.sleep(.8)
    call("a", "screenshot.capture", filename="stand.png")
    board = lit["serial"] - 3
    action("a", f"remove {desk}", 0, True)
    action("a", f"copy {board}", 0)
    action("b", f"take {board}", 0, True)
    action("a", f"take {board}")
    moved = action("a", "put held 1400 0 0 1 0")
    assert [part["id"] for part in moved["rows"][-4:]] == list(range(board, board+4))
    copied = action("a", f"put copy 1200 90 0 0 {desk}")
    assert len(set(p["id"] for p in copied["rows"])) == len(copied["rows"])
    action("a", "undo")
    action("a", f"remove {desk}")
    action("a", f"remove {board+2}")
    call("b", "screenshot.capture", filename="assembly.png")
    # Exercise the same draft and save actions exposed by the workshop editor.
    cmd("a", "editor open")
    cmd("a", "editor draft")
    cmd("a", "editor guide")
    for _ in range(3):
        cmd("a", "editor next")
    time.sleep(.4)
    call("a", "screenshot.capture", filename="draft.png")
    cmd("a", "editor next")
    cmd("a", "editor spatial")
    time.sleep(.7)
    call("a", "screenshot.capture", filename="spatial.png")
    saved = action("a", "editor save", 0)
    assert len(saved["book"][0]["pieces"]) == 4 and not saved["editor"]
    assert len(saved["plans"]) == 1 and not cmd("b")["plans"]
    cmd("a", "editor library")
    time.sleep(.4)
    call("a", "screenshot.capture", filename="plans.png")
    cmd("a", "editor close")
    wall = action("a", "put copy 1200 0 675 2 0")
    assert wall["rows"][-1]["k"] == "section"
    cmd("a", "layout inspect")
    call("a", "movement.set", look_yaw=3.14159, look_pitch=-.12, ttl_ms=6000)
    time.sleep(1)
    call("a", "screenshot.capture", filename="window.png")
    action("a", "undo")
    call("a", "movement.set", look_yaw=3.40, look_pitch=-.41, ttl_ms=6000)
    time.sleep(.8)
    cmd("a", "layout cabin")
    game.wait(lambda: cmd("a")["preview"][:1] == ["cabin"] and not cmd("a")["blocked"],
              "room preview")
    call("a", "screenshot.capture", filename="layout.png")
    placed = action("a", "place")
    assert len(placed["rows"]) == len(wall["rows"]) + 14
    action("a", "undo")
    room = action("a", "cabin 1300 675 2 2 2")
    panels = room["rows"][-15:-8]
    assert all(p["k"] == "section" and p["pieces"] == saved["book"][0]["pieces"] for p in panels)
    assert len({p["id"] for p in panels}) == 7
    for kind in ("floor", "roof"):
        assert sum(p["k"] == kind for p in room["rows"][-8:]) == 4
    cmd("a", "layout inspect")
    call("a", "movement.set", look_yaw=3.35, look_pitch=-.12, ttl_ms=6000)
    time.sleep(.6)
    call("a", "screenshot.capture", filename="room.png")
    action("a", "cabin 1300 675 2 2 2", 0, True)
    action("b", "group double " + " ".join(str(p["id"]) for p in panels if p["t"] == 0), 0)
    assert len(cmd("b")["book"][0]["pieces"]) == 8
    action("b", "use double", 0)
    action("b", "forget double", 0)
    cmd("a", "layout single")
    cmd("a", "editor open")
    cmd("a", "editor battery")
    time.sleep(.7)
    call("a", "screenshot.capture", filename="battery.png")
    cmd("a", "editor rotate Y 90")
    battery = action("a", "editor save", 0)["book"][0]["pieces"]
    assert len(battery) == 10 and len(battery[4]) == 10
    installed = action("a", "put copy 1200 0 0 0 0")
    assert installed["rows"][-1]["pieces"] == battery
    cmd("a", "editor open")
    cmd("a", "editor new")
    cmd("a", "editor kind:3")
    cmd("a", "editor rotate Z 90")
    cmd("a", "editor frame")
    time.sleep(.6)
    call("a", "screenshot.capture", filename="rotated.png")
    turned = action("a", "editor save", 0)["book"][0]["pieces"][0]
    assert turned[4:7] == [75, 50, 50] and turned[9] == "yX"
    action("a", "put copy 1300 0 0 1 0")
    cmd("a", "editor open")
    cmd("a", "editor digits")
    time.sleep(.7)
    call("a", "screenshot.capture", filename="digits.png")
    sign = action("a", "editor save", 0)["book"][0]["pieces"]
    assert len(sign) == 11 and [p[0] for p in sign[1:]] == ["digit_"+str(i) for i in range(10)]
    assert all(p[3] == sign[0][6]-1 for p in sign[1:])
    placed = action("a", "put copy 1200 0 100 0 0")
    assert placed["rows"][-1]["pieces"] == sign
    cmd("a", "layout inspect")
    call("a", "movement.set", look_yaw=0, look_pitch=-.48, ttl_ms=5000)
    time.sleep(.9)
    call("a", "screenshot.capture", filename="sign.png")
    cmd("a", "layout single")
    cmd("a", "editor open")
    cmd("a", "editor new")
    cmd("a", "editor mesh gear")
    cmd("a", "editor mesh star")
    cmd("a", "editor move X -8")
    time.sleep(.6)
    call("a", "screenshot.capture", filename="shapes.png")
    custom = action("a", "editor save", 0)["book"][0]["pieces"]
    assert custom[0][0] == "gear" and custom[1][0] == "star" and custom[1][1] == 40
    action("a", "put copy 1050 0 100 0 0")
    game.check()
    (game.folder / "workshop.json").write_text(json.dumps(
        dict(head=game.head, steps=steps, initial=len(initial["rows"])), ensure_ascii=False, indent=2), encoding="utf-8")
    print("WORKSHOP_PASS", game.head, game.folder, flush=True)


if __name__ == "__main__":
    preflight(GODOT)
    modules = "--modules" in sys.argv
    mounts = "--mounts" in sys.argv
    os.environ.update(DWS_EARTH_MVP="1", DWS_EARTH_WORKSHOP="1", DWS_EARTH_TEST_START="16.4,0,-12" if modules else "5,0,-6" if mounts else "12,0,3",
                      DWS_DUEL="0", DWS_EARTH_KART="0")
    session = Session(GODOT, True)
    try:
        session.boot()
        run(session, mounts, "--materials" in sys.argv, "--grid" in sys.argv, modules)
    finally:
        session.close()
